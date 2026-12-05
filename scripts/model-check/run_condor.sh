#!/bin/bash
# Runs on the agent host: run_condor.sh <module> <cfg> [TLC args]. Writes <cfg>.out and <cfg>.json
# (the counterexample, if any) next to the model, and prints the summary.
cd "$(dirname "$0")"
mc=$1; cfg=$2; shift 2
T=${TLC_TOOLS:-/mnt/home/jiayiwei/scratch/trace-model/tools}
"$T/jdk/bin/java" -XX:+UseParallelGC -Xmx${TLC_HEAP:-64g} -cp "$T/tla2tools.jar" tlc2.TLC -deadlock \
  -workers ${TLC_WORKERS:-16} -metadir /tmp/cotabby-mc/$cfg-$$ -config $cfg.cfg -dumpTrace json $cfg.json "$@" $mc.tla > $cfg.out 2>&1
rm -rf /tmp/cotabby-mc/$cfg-$$
grep -E "violated|distinct states|Finished|Error" $cfg.out | tail -5
