#!/bin/bash
export PATH="/usr/local/bin:/usr/bin:/bin:$PATH"
MASTER="7814894b334a"
WORKER="floci-worker-2"
KUBECTL="sudo docker exec $MASTER kubectl"

# 1. Scale UP: If any pods are Pending, start floci-worker-2
PENDING_PODS=$($KUBECTL get pods -A --field-selector status.phase=Pending --no-headers 2>/dev/null | wc -l)

if [ "$PENDING_PODS" -gt 0 ]; then
  IS_RUNNING=$(sudo docker inspect -f '{{.State.Running}}' "$WORKER" 2>/dev/null)
  if [ "$IS_RUNNING" = "false" ]; then
    echo "$(date): $PENDING_PODS pending pod(s) detected -> Starting $WORKER"
    sudo docker start "$WORKER"
  fi
  exit 0
fi

# 2. Scale DOWN: Only stop floci-worker-2 when 0 workload pods remain on it
IS_RUNNING=$(sudo docker inspect -f '{{.State.Running}}' "$WORKER" 2>/dev/null)
if [ "$IS_RUNNING" = "true" ]; then
  ACTIVE_PODS=$($KUBECTL get pods -A --field-selector spec.nodeName="$WORKER" --no-headers 2>/dev/null | grep -Ev "^(kube-system|metallb-system)" | wc -l)
  if [ "$ACTIVE_PODS" -eq 0 ]; then
    sleep 10
    STILL_ACTIVE=$($KUBECTL get pods -A --field-selector spec.nodeName="$WORKER" --no-headers 2>/dev/null | grep -Ev "^(kube-system|metallb-system)" | wc -l)
    PENDING_AGAIN=$($KUBECTL get pods -A --field-selector status.phase=Pending --no-headers 2>/dev/null | wc -l)
    if [ "$STILL_ACTIVE" -eq 0 ] && [ "$PENDING_AGAIN" -eq 0 ]; then
      echo "$(date): 0 workload pods on $WORKER -> Stopping $WORKER"
      sudo docker stop "$WORKER"
    fi
  fi
fi
