#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
mode=${1:-test}
[[ "$mode" == test || "$mode" == live ]] || exit 2
if [[ "$mode" == live ]]; then
  # Keep credentials out of the environment of all tools except Secret creation.
  for key in SLACK_WEBHOOK_URL SMTP_HOSTPORT SMTP_USER SMTP_PASSWORD SMTP_FROM SMTP_TO; do
    [[ -n "${!key:-}" ]] || { echo "Missing $key" >&2; exit 2; }
    export -n "$key"
  done
fi
for tool in docker kind kubectl helm python3 curl; do command -v "$tool" >/dev/null; done
# Keep the entire lab separate from the user's current context and cloud clusters.
mkdir -p ../.local/lab3
export KUBECONFIG="$PWD/../.local/lab3/kubeconfig"
kind create cluster --name nt548-lab3 --config kind.yaml \
  --image kindest/node:v1.33.4@sha256:25a6018e48dfcaee478f4a59af81157a437f15e6e140bf103f85a2e7cd0cbbf2
node_ip=$(docker inspect -f '{{.NetworkSettings.Networks.kind.IPAddress}}' nt548-lab3-control-plane)
helm upgrade --install cilium cilium --namespace kube-system \
  --repo https://helm.cilium.io --version 1.18.5 -f cilium.yaml \
  --set k8sServiceHost="$node_ip" --set k8sServicePort=6443 --wait --timeout 6m
kubectl wait --for=condition=Ready node --all --timeout=120s
kubectl -n kube-system rollout status deploy/coredns --timeout=120s
kubectl -n kube-system exec ds/cilium -- cilium-dbg status --brief
helm upgrade --install cert-manager cert-manager --namespace cert-manager --create-namespace \
  --repo https://charts.jetstack.io --version v1.18.2 --set crds.enabled=true --wait --timeout 5m
kubectl create namespace monitoring
kubectl create namespace eightd
docker build -t nt548/lab3:1 app
kind load docker-image nt548/lab3:1 --name nt548-lab3
kubectl apply -f app.yaml
if [[ "$mode" == test ]]; then
  kubectl apply -f receiver.yaml
fi
(
  if [[ "$mode" == live ]]; then
    export SLACK_WEBHOOK_URL SMTP_HOSTPORT SMTP_USER SMTP_PASSWORD SMTP_FROM SMTP_TO
  fi
  python3 notify.py "$mode"
)
unset SLACK_WEBHOOK_URL SMTP_HOSTPORT SMTP_USER SMTP_PASSWORD SMTP_FROM SMTP_TO
for dashboard in dashboards/*.json; do
  name=$(basename "$dashboard" .json)
  kubectl -n monitoring create configmap "$name" --from-file="$dashboard"
  kubectl -n monitoring label configmap "$name" grafana_dashboard=1
done
helm upgrade --install lab3 kube-prometheus-stack --namespace monitoring \
  --repo https://prometheus-community.github.io/helm-charts --version 77.12.0 \
  -f values.yaml --wait --timeout 8m
kubectl apply -f ingress.yaml -f monitor.yaml
kubectl -n monitoring wait --for=condition=Ready certificate/lab3-uis --timeout=120s
kubectl -n monitoring get secret lab3-tls -o jsonpath='{.data.tls\.crt}' | base64 -d > ../.local/lab3/tls.crt
kubectl -n eightd rollout status deployment --timeout=120s
kubectl -n monitoring rollout status statefulset --timeout=180s
kubectl -n monitoring get ingress,svc,servicemonitor,prometheusrule
helm list -A
kubectl get pods -A
