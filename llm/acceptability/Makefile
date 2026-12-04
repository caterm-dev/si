.DEFAULT_GOAL := help
.PHONY: help setup check smoke data bulk-data pretrain finetune size prepare train evaluate infer export

help:
	@printf '%s\n' 'Offline acceptability classifier:' \
	  '  setup/check/smoke/size; data ARGS="--output PATH" for the local pilot' \
	  '  bulk-data ARGS="--output PATH" for large edit/weak-label datasets' \
	  '  pretrain/finetune ARGS="..." for the two training stages' \
	  '  prepare/train/evaluate/infer/export ARGS="..."' \
	  'Each command is independent. Only smoke chains synthetic stages.'

setup check smoke data bulk-data pretrain finetune:
	./scripts/$@.sh $(ARGS)

size prepare train evaluate infer export:
	./scripts/stage.sh $@ $(ARGS)
