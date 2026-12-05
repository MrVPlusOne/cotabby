#!/bin/bash
# Copies the model to the Condor shared scratch (MODEL_CHECK_ROOT), where TLC runs on the agent
# host; `takode exec` refuses large commands, so the archive goes in 60 KB chunks.
set -euo pipefail
cd "$(dirname "$0")"
ROOT=${MODEL_CHECK_ROOT:-/mnt/home/jiayiwei/scratch/cotabby-model-check}
HOST=${MODEL_CHECK_HOST:-fv-agent-host}
TMP=$ROOT/upload-$$.tgz.b64
B64=$(tar -czf - *.tla *.cfg run_condor.sh trace.py | base64 -w0)
takode exec --host "$HOST" -- "mkdir -p $ROOT && rm -f $TMP" >/dev/null
for ((i = 0; i < ${#B64}; i += 60000)); do
  takode exec --host "$HOST" -- "printf %s '${B64:i:60000}' >> $TMP" >/dev/null
done
takode exec --host "$HOST" -- "set -e; cd $ROOT; base64 -d $TMP | tar -xzf -; rm -f $TMP" >/dev/null
echo "synced to $HOST:$ROOT"
