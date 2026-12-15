"""Explicit cumulative-catalog preparation, training, evaluation and export."""
import argparse
import json
import os
from pathlib import Path
import subprocess
import sys

REPO=Path(__file__).resolve().parents[4]
sys.path.insert(0,str(REPO))
from llm.reranker_large.scripts.retention import catalog
from llm.reranker_large.scripts.retention.prepare import prepare, verify


def main():
    default=REPO/'llm/reranker_large'
    parser=argparse.ArgumentParser(description=__doc__)
    stages=parser.add_subparsers(dest='stage',required=True)
    for name in ['catalog','register','prepare','train','evaluate','export']:
        sub=stages.add_parser(name)
        if name in ['catalog','register','prepare']:
            sub.add_argument('--catalog',type=Path,default=default/'data/authored/retention/catalog.json')
        if name=='register':
            sub.add_argument('--id',required=True);sub.add_argument('--file',type=Path,required=True)
            sub.add_argument('--origin',required=True);sub.add_argument('--human-reviewed',action='store_true')
        if name=='prepare':
            sub.add_argument('--base-bundle',type=Path,default=REPO/'Data/RerankerLarge')
            sub.add_argument('--old-pools',type=Path,default=default/'data/prepared/student-15m-v1/teacher-app-v4-sequence-kd-v1')
            sub.add_argument('--config',type=Path,default=default/'configs/retention.json')
            sub.add_argument('--output',type=Path,required=True)
        if name in ['train','evaluate','export']:sub.add_argument('--data',type=Path,required=True)
        if name=='train':
            sub.add_argument('--run',type=Path,required=True);sub.add_argument('--device',choices=['mps','cpu','cuda','auto'],default='mps')
            sub.add_argument('--threads',type=int,default=4);sub.add_argument('--steps',type=int)
            sub.add_argument('--resume',action='store_true');sub.add_argument('--check-only',action='store_true')
        if name in ['evaluate','export']:
            sub.add_argument('--checkpoint',type=Path,required=True);sub.add_argument('--output',type=Path,required=True)
        if name=='export':sub.add_argument('--report',type=Path)
    args=parser.parse_args()
    if args.stage in ['train','evaluate','export']:
        data=args.data.resolve();identity=verify(data)['dataset_id']
        frozen=data/'runtime/llm/reranker_large/scripts/retention/cli.py'
        if Path(__file__).resolve()!=frozen.resolve():
            forwarded=[args.stage,'--data',str(data),'--run',str(args.run.resolve())] if args.stage=='train' else [
                args.stage,'--data',str(data),'--checkpoint',str(args.checkpoint.resolve()),'--output',str(args.output.resolve())]
            if args.stage=='train':
                forwarded+=['--device',args.device,'--threads',str(args.threads)]
                if args.steps is not None:forwarded+=['--steps',str(args.steps)]
                if args.resume:forwarded+=['--resume']
                if args.check_only:forwarded+=['--check-only']
            elif args.stage=='export' and args.report:forwarded+=['--report',str(args.report.resolve())]
            subprocess.run([sys.executable,str(frozen),*forwarded],env=dict(os.environ,PYTHONDONTWRITEBYTECODE='1'),check=True)
            return
    if args.stage=='catalog':result,_=catalog.load(args.catalog)
    elif args.stage=='register':
        catalog.register(args.catalog,args.id,args.file,args.origin,args.human_reviewed);result,_=catalog.load(args.catalog)
    elif args.stage=='prepare':result=prepare(args.catalog,args.base_bundle,args.old_pools,args.config,args.output)
    else:
        from llm.reranker_large.scripts.retention import train as trainer
        if args.stage=='train':result=trainer.train(args.data,args.run,args.device,args.steps,args.resume,args.check_only,args.threads)
        elif args.stage=='evaluate':result=trainer.evaluate(args.data,args.checkpoint,args.output)
        else:result=trainer.export(args.data,args.checkpoint,args.output,args.report)
    print(json.dumps(result,ensure_ascii=False,indent=2,allow_nan=False))


if __name__=='__main__':main()
