#!/bin/bash
WORKER="floci-worker-2"
export KUBECONFIG="/home/matrix/.kube/config"

# 1. Scale UP: If any pods are Pending, start floci-worker-2
PENDING_PODS=$(kubectl get pods -A --field-selector status.phase=Pending --no-headers 2>/dev/null | wc -l)

if [ "$PENDING_PODS" -gt 0 ]; then
  IS_RUNNING=$(sg docker -c "docker inspect -f '{{.State.Running}}' $WORKER" 2>/dev/null)
  if [ "$IS_RUNNING" = "false" ]; then
    echo "$(date): $PENDING_PODS pending pod(s) detected -> Starting $WORKER"
    sg docker -c "docker start $WORKER"
  fi
  exit 0
fi

# 2. Scale DOWN: Only stop floci-worker-2 when 0 workload pods remain on it
IS_RUNNING=$(sg docker -c "docker inspect -f '{{.State.Running}}' $WORKER" 2>/dev/null)
if [ "$IS_RUNNING" = "true" ]; then
  ACTIVE_PODS=$(kubectl get pods -A --field-selector spec.nodeName="$WORKER" --no-headers 2>/dev/null | grep -Ev "^(kube-system|metallb-system)" | wc -l)
  if [ "$ACTIVE_PODS" -eq 0 ]; then
    sleep 5
    STILL_ACTIVE=$(kubectl get pods -A --field-selector spec.nodeName="$WORKER" --no-headers 2>/dev/null | grep -Ev "^(kube-system|metallb-system)" | wc -l)
    if [ "$STILL_ACTIVE" -eq 0 ]; then
      echo "$(date): 0 workload pods on $WORKER -> Stopping $WORKER"
      sg docker -c "docker stop $WORKER"
    fi
  fi
fi
