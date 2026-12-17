#!/bin/bash

readonly DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" > /dev/null 2>&1 && pwd)"

function startMonitoring() {
    ssh $1 "tmux kill-session -t resource_monitoring"
    ssh $1 "tmux new-session -d -s resource_monitoring"
    ssh $1 "sudo apt-get install -y python3-pip && pip3 install psutil"
    scp $DIR/monitoring.py $1:~/monitoring_total.py
    ssh $1 "tmux send-keys -t resource_monitoring 'python3 ~/monitoring_total.py' ENTER"
}

for ip in "$@"
do
    startMonitoring $ip &
done

wait
