"""Resume-bound incremental training on a frozen cumulative example snapshot."""
import copy
import math
from pathlib import Path
import random

import torch
from torch.nn import functional as F

from llm.pinyin_to_text.common import file_hash, fingerprint, read_json, read_jsonl, write_json
from llm.reranker_small.runtime import load_checkpoint, seed_everything, select_device
from .prepare import verify
from .runtime import export_half, load_model, measure, score


def epoch_order(rng, weights):
    # Weighted sampling without replacement prioritizes hard cases while
    # guaranteeing that each complete pass visits every training example.
    return sorted(range(len(weights)), key=lambda i: rng.random() ** (1. / weights[i]), reverse=True)


def train(data, run, device_name='mps', steps=None, resume=False, check_only=False, threads=4):
    data,run=Path(data).resolve(),Path(run).resolve()
    manifest=verify(data);config=read_json(data/'config.json');settings=manifest['settings']
    budget=config['steps'] if steps is None else steps
    if type(budget) is not int or not 0<budget<=config['steps'] or threads<=0:
        raise ValueError('Step budget must fit the frozen schedule; threads must be positive')
    if run.exists() and not resume:
        raise FileExistsError('Use a fresh run directory or explicitly resume its unchanged dataset')
    if resume and not run.exists():raise FileNotFoundError('No run to resume')
    torch.set_num_threads(threads)
    device=select_device('cpu' if check_only else device_name)
    seed_everything(config['seed'])
    model,tokenizer,metadata=load_model(data/'base');model.to(device)
    new=list(read_jsonl(data/'train.jsonl'));old=list(read_jsonl(data/'old-train.jsonl'))
    validation=list(read_jsonl(data/'validation.jsonl'));old_validation=list(read_jsonl(data/'old-validation.jsonl'))
    identity=dict(dataset_id=manifest['dataset_id'],device=str(device),threads=threads,torch_version=str(torch.__version__))
    if check_only:
        return dict(training_started=False,**identity,batches=len(manifest['batches']),new_examples=len(new),old_pools=len(old),max_steps=budget)
    updated={name for name,_ in model.named_parameters() if any(name.startswith(f'blocks.{i}.') for i in
             range(max(0,metadata['model']['layers']-config['top_layers']),metadata['model']['layers']))}
    parameters=[p for name,p in model.named_parameters() if name in updated]
    if not parameters:raise ValueError('No model parameters selected')
    # Keep the full gradient graph on MPS; only the explicit optimizer group can
    # update weights. Frozen values are checked at each checkpoint boundary.
    optimizer=torch.optim.AdamW(parameters,lr=config['learning_rate'],betas=(.9,.95),weight_decay=.01)
    frozen={name:p.detach().cpu().clone() for name,p in model.named_parameters() if name not in updated}
    teacher={};model.eval()
    with torch.inference_mode():
        for row in old:
            values,_=score(model,tokenizer,row,device,settings);teacher[row['id']]=values.cpu().tolist()
    baseline_new,base_new_details=measure(data/'bin/scorer',data/'base',new,tokenizer,settings)
    baseline_val,_=measure(data/'bin/scorer',data/'base',validation,tokenizer,settings)
    weights=[config['hard_sampling_weight'] if d['margin'] is not None and d['margin']<config['margin_bits'] else 1. for d in base_new_details]
    rng=random.Random(config['seed']);step=0;best_key=None;best_step=0;old_order=[];old_cursor=0
    new_order=[];new_cursor=0;new_epochs=0
    if resume:
        saved=torch.load(run/'last.pt',map_location='cpu',weights_only=True)
        if saved.get('retention_identity')!=identity:
            raise ValueError('Resume requires the same dataset, model, runtime, device, PyTorch and threads')
        if saved['step']>=budget:raise ValueError('Run already reached the requested budget')
        model.load_state_dict(saved['model']);optimizer.load_state_dict(saved['optimizer'])
        step=saved['step'];best_key=saved['best_key'];best_step=saved['best_step']
        rng.setstate(saved['sampling_rng']);old_order=saved['old_order'];old_cursor=saved['old_cursor']
        new_order=saved['new_order'];new_cursor=saved['new_cursor'];new_epochs=saved['new_epochs']
        torch.set_rng_state(saved['torch_rng'])
        if device.type=='mps':torch.mps.set_rng_state(saved['device_rng'])
        elif device.type=='cuda':torch.cuda.set_rng_state(saved['device_rng'])
    else:
        run.mkdir(parents=True)
        write_json(run/'run.json',dict(identity=identity,prepared_data=str(data),config=config,
                                      updated_parameters=sum(p.numel() for p in parameters),baseline_new=baseline_new,baseline_validation=baseline_val))
    payload_config=dict(schema_version=1,stage='retention',model=metadata['model'],
                        scoring=dict(length_penalty=metadata.get('length_penalty',1.0),
                                     protocol='si-app-model-adjustment-v4',**settings))

    def checkpoint(path):
        value=dict(schema_version=1,kind='si-character-lm',stage='score-retention',step=step,
            dataset_id=manifest['dataset_id'],config=payload_config,tokenizer=tokenizer.to_dict(),tokenizer_digest=tokenizer.digest,
            model={k:v.detach().cpu().clone() for k,v in model.state_dict().items()},
            optimizer=optimizer.state_dict(),retention_identity=identity,best_key=best_key,best_step=best_step,
            sampling_rng=rng.getstate(),old_order=old_order,old_cursor=old_cursor,torch_rng=torch.get_rng_state(),
            new_order=new_order,new_cursor=new_cursor,new_epochs=new_epochs,
            device_rng=torch.mps.get_rng_state() if device.type=='mps' else torch.cuda.get_rng_state() if device.type=='cuda' else None)
        temporary=path.with_suffix('.tmp');torch.save(value,temporary);temporary.replace(path)

    while step<budget:
        step+=1
        if new_cursor==len(new_order):
            new_order=epoch_order(rng,weights);new_cursor=0;new_epochs+=1
        batch=[new[i] for i in new_order[new_cursor:new_cursor+config['new_batch']]]
        new_cursor+=len(batch)
        if old_cursor+config['old_batch']>len(old_order):
            old_order=list(range(len(old)));rng.shuffle(old_order);old_cursor=0
        old_batch=[old[i] for i in old_order[old_cursor:old_cursor+config['old_batch']]];old_cursor+=len(old_batch)
        rate=config['learning_rate']*(step/config['warmup'] if step<=config['warmup'] else
             .1+.9*(1+math.cos(math.pi*(step-config['warmup'])/(config['steps']-config['warmup'])))/2)
        for group in optimizer.param_groups:group['lr']=rate
        model.zero_grad(set_to_none=True);model.eval();new_loss=0.
        for row in batch:
            values,selected=score(model,tokenizer,row,device,settings);index=selected.index(row['target'])
            negative=torch.cat([values[:index],values[index+1:]])
            loss=config['new_rank_weight']*F.relu(config['margin_bits']+negative.max()-values[index])/len(batch)
            loss.backward();new_loss+=float(loss.detach())
        old_loss=0.
        for row in old_batch:
            values,_=score(model,tokenizer,row,device,settings);prior=values.new_tensor(teacher[row['id']]);reference=int(prior.argmax())
            current=values-values[reference];previous=prior-prior[reference]
            gap=F.smooth_l1_loss(current,previous,beta=config['huber_beta_bits'])
            mask=torch.arange(len(values),device=device).ne(reference)
            order_loss=F.relu((-.5*previous[mask]).clamp(min=0,max=.2)+current[mask]).mean()
            loss=(config['old_gap_weight']*gap+config['old_order_weight']*order_loss)/len(old_batch)
            loss.backward();old_loss+=float(loss.detach())
        norm=torch.nn.utils.clip_grad_norm_(parameters,1.,error_if_nonfinite=True);optimizer.step()
        record=dict(step=step,new_loss=new_loss,old_loss=old_loss,gradient_norm=float(norm),
                    new_epoch=new_epochs,new_epoch_examples=new_cursor)
        if step%config['check_every']==0 or step==budget:
            for name,p in model.named_parameters():
                if name in frozen and not torch.equal(p.detach().cpu(),frozen[name]):raise ValueError('Frozen parameter changed: '+name)
            snapshot=export_half(model,metadata,run/f'snapshots/step-{step:06d}')
            val,_=measure(data/'bin/scorer',snapshot,validation,tokenizer,settings)
            retained,_=measure(data/'bin/scorer',snapshot,old_validation,tokenizer,settings,True)
            fitted,_=measure(data/'bin/scorer',snapshot,new,tokenizer,settings)
            eligible=(val['raw_top1']>=baseline_val['raw_top1'] and val['final_top1']>=baseline_val['final_top1'] and
                      fitted['raw_top1']>=baseline_new['raw_top1'] and retained['raw_flips']<=config['old_flip_budget'] and
                      retained['final_flips']<=config['old_flip_budget'] and retained['gap_drift']<=config['gap_drift_limit_bits'])
            key=(-retained['raw_flips'],-retained['final_flips'],val['final_top1'],val['raw_top1'],fitted['raw_top1'],-retained['gap_drift'])
            if eligible and (best_key is None or key>tuple(best_key)):
                best_key=key;best_step=step;checkpoint(run/'best.pt')
            record.update(validation=val,retention=retained,train_fit=fitted,eligible=eligible,best_step=best_step)
            checkpoint(run/'last.pt')
        with (run/'metrics.jsonl').open('a') as stream:
            import json
            stream.write(json.dumps(record,allow_nan=False)+'\n')
    verify(data)
    result=dict(steps=step,best_step=best_step,checkpoint=str(run/('best.pt' if best_step else 'last.pt')),
                eligible_checkpoint=bool(best_step),dataset_id=manifest['dataset_id'],
                catalog_batches=len(manifest['batches']),test_used_for_selection=False,production_replaced=False)
    write_json(run/'result.json',result)
    return result


def evaluate(data, checkpoint, output):
    data,output=Path(data).resolve(),Path(output)
    if output.exists():raise FileExistsError('Use a fresh evaluation report')
    manifest=verify(data);payload,model,tokenizer=load_checkpoint(checkpoint,torch.device('cpu'))
    if payload['dataset_id']!=manifest['dataset_id']:raise ValueError('Checkpoint belongs to a different dataset')
    import tempfile
    with tempfile.TemporaryDirectory() as work:
        bundle=export_half(model,read_json(data/'base/model.json'),Path(work)/'model')
        rows=list(read_jsonl(data/'test.jsonl'))
        current,details=measure(data/'bin/scorer',bundle,rows,tokenizer,manifest['settings'])
        baseline,_=measure(data/'bin/scorer',data/'base',rows,tokenizer,manifest['settings'])
        old=list(read_jsonl(data/'old-test.jsonl'))
        _,old_base=measure(data/'bin/scorer',data/'base',[dict(r,target='',language='zh-Hans') for r in old],tokenizer,manifest['settings'])
        for row,prior in zip(old,old_base):
            row.update(baseline_scores=prior['scores'],baseline_raw_first=prior['raw_first'],baseline_final_first=list(prior['final_first']))
        retained,_=measure(data/'bin/scorer',bundle,old,tokenizer,manifest['settings'],True)
    result=dict(dataset_id=manifest['dataset_id'],checkpoint_sha256=file_hash(checkpoint),baseline=baseline,
                current=current,old_retention=retained,details=details,
                label_status='Explicit catalog intentions; old model reproduction is not a correctness label')
    write_json(output,result);return result


def export(data, checkpoint, output, report=None):
    import json
    import shutil
    import tempfile
    from llm.export_rust import export as export_rust
    data,output=Path(data).resolve(),Path(output).resolve()
    manifest=verify(data)
    payload,_,_=load_checkpoint(checkpoint,torch.device('cpu'))
    if payload['dataset_id']!=manifest['dataset_id']:raise ValueError('Checkpoint belongs to a different dataset')
    if output.exists():raise FileExistsError('Use a fresh model export directory')
    evaluation=read_json(report) if report else None
    if evaluation and evaluation.get('checkpoint_sha256')!=file_hash(checkpoint):raise ValueError('Evaluation is for another checkpoint')
    output.parent.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(dir=output.parent,prefix='.retention-export-') as work:
        work=Path(work);export_rust('reranker',Path(checkpoint),work/'fp32')
        _,model,_=load_checkpoint(checkpoint,torch.device('cpu'))
        bundle=export_half(model,read_json(work/'fp32/model.json'),work/'bundle')
        metadata=read_json(bundle/'model.json');metadata['checkpoint_sha256']=file_hash(checkpoint)
        write_json(bundle/'model.json',metadata)
        # Preserve all inherited notices, including the source inventory. Keep
        # current-run identity distinct from the archived parent metadata.
        for name in ['notices','metadata']:
            if (data/'base'/name).exists():shutil.copytree(data/'base'/name,bundle/name)
        ancestry=bundle/'metadata/lineage'/('parent-'+file_hash(data/'base/model.json')[:12]);ancestry.mkdir(parents=True)
        for name in ['manifest.json','model.json','NOTICE.md','source-lock.json']:
            if (data/'base'/name).exists():shutil.copyfile(data/'base'/name,ancestry/name)
        sources=read_json(data/'base/source-lock.json')
        sources['cumulative_retention']=dict(dataset_id=manifest['dataset_id'],catalog_identity=manifest['catalog_identity'],
                                              batches=manifest['batches'],authored_counts=manifest['counts'])
        write_json(bundle/'source-lock.json',sources)
        write_json(bundle/'training-data.json',dict(dataset_id=manifest['dataset_id'],counts=manifest['counts'],batches=manifest['batches']))
        if evaluation:write_json(bundle/'evaluation.json',evaluation)
        (bundle/'NOTICE.md').write_text('# Score-retention model export\n\n'
            'Derived from the frozen base model with explicitly catalogued additions and old-score preservation. '
            'See source-lock.json and inherited notices/ and metadata/ for attribution and source-specific terms. '
            'Authored intentions are not automatically human-reviewed gold. No blanket model-weight license is assigned.\n')
        files={str(p.relative_to(bundle)):file_hash(p) for p in sorted(bundle.rglob('*')) if p.is_file()}
        write_json(bundle/'manifest.json',dict(schema_version=1,kind='si-character-lm-rust-inference',
            checkpoint_sha256=file_hash(checkpoint),dataset_id=manifest['dataset_id'],step=payload['step'],
            automatically_promoted=False,files=files))
        bundle.rename(output)
    return dict(output=str(output),dataset_id=manifest['dataset_id'],automatically_promoted=False)
