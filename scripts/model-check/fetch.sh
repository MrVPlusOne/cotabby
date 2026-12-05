#!/bin/bash
# fetch.sh <cfg>: prints the agent host's counterexample <cfg>.json compactly (trace.py runs there).
ROOT=${MODEL_CHECK_ROOT:-/mnt/home/jiayiwei/scratch/cotabby-model-check}
PY=${MODEL_CHECK_PYTHON:-/mnt/home/jiayiwei/scratch/trace-model/tools/python/bin/python3}
takode exec --host "${MODEL_CHECK_HOST:-fv-agent-host}" -- "cd $ROOT && $PY -I trace.py $1.json" 2>/dev/null | grep -v '^\[x-'
