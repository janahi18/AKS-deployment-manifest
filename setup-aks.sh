#!/bin/bash
# ─────────────────────────────────────────
# Project 2: AKS Cluster Setup Script
# Run this once to set up the AKS cluster
# ─────────────────────────────────────────

set -euo pipefail

# ── Variables ──────────────────────────────────────────
RESOURCE_GROUP="rg-myapp-prod"
LOCATION="eastus"
CLUSTER_NAME="aks-myapp-prod"
ACR_NAME="myacrprod"
NODE_COUNT=3
NODE_SIZE="Standard_D4s_v3"
K8S_VERSION="1.28.3"
VNET_NAME="vnet-aks-prod"
SUBNET_NAME="subnet-aks-nodes"

echo "🚀 Starting AKS Setup..."

# ── 1. Create Resource Group ───────────────────────────
echo "📦 Creating Resource Group..."
az group create \
  --name $RESOURCE_GROUP \
  --location $LOCATION

# ── 2. Create Virtual Network ──────────────────────────
echo "🌐 Creating Virtual Network..."
az network vnet create \
  --resource-group $RESOURCE_GROUP \
  --name $VNET_NAME \
  --address-prefixes 10.0.0.0/8 \
  --subnet-name $SUBNET_NAME \
  --subnet-prefix 10.240.0.0/16

SUBNET_ID=$(az network vnet subnet show \
  --resource-group $RESOURCE_GROUP \
  --vnet-name $VNET_NAME \
  --name $SUBNET_NAME \
  --query id -o tsv)

# ── 3. Create Azure Container Registry ────────────────
echo "📦 Creating ACR..."
az acr create \
  --resource-group $RESOURCE_GROUP \
  --name $ACR_NAME \
  --sku Premium \
  --admin-enabled false \
  

ACR_ID=$(az acr show --name $ACR_NAME --query id -o tsv)

# ── 4. Create AKS Cluster ──────────────────────────────
echo "☸️  Creating AKS Cluster..."
az aks create \
  --resource-group $RESOURCE_GROUP \
  --name $CLUSTER_NAME \
  --node-count 2 \
  --node-vm-size Standard_DC2ds_v3 \
  --enable-managed-identity \
  --generate-ssh-keys

# ── 5. Attach ACR to AKS ──────────────────────────────
echo "🔗 Attaching ACR to AKS..."
az aks update \
  --name $CLUSTER_NAME \
  --resource-group $RESOURCE_GROUP \
  --attach-acr $ACR_ID

# ── 6. Add System Node Pool ───────────────────────────
echo "⚙️  Configuring node pools..."
# Taint system node pool
az aks nodepool update \
  --cluster-name $CLUSTER_NAME \
  --resource-group $RESOURCE_GROUP \
  --name nodepool1 \
  --node-taints CriticalAddonsOnly=true:NoSchedule

# Add user node pool for apps
az aks nodepool add \
  --cluster-name $CLUSTER_NAME \
  --resource-group $RESOURCE_GROUP \
  --name userpool \
  --node-count 3 \
  --node-vm-size $NODE_SIZE \
  --mode User \
  --enable-cluster-autoscaler \
  --min-count 2 \
  --max-count 20 \
  

# ── 7. Get Credentials ────────────────────────────────
echo "🔑 Getting kubeconfig..."
az aks get-credentials \
  --resource-group $RESOURCE_GROUP \
  --name $CLUSTER_NAME \
  --overwrite-existing

# ── 8. Install Ingress Controller ─────────────────────
echo "🌍 Installing NGINX Ingress Controller..."
helm repo add ingress-nginx https://kubernetes.github.io/ingress-nginx
helm repo update
helm upgrade --install ingress-nginx ingress-nginx/ingress-nginx \
  --namespace ingress-nginx \
  --create-namespace \
  --set controller.replicaCount=2 \
  --set controller.service.annotations."service\.beta\.kubernetes\.io/azure-load-balancer-health-probe-request-path"=/healthz

# ── 9. Install cert-manager ───────────────────────────
echo "🔒 Installing cert-manager..."
helm repo add jetstack https://charts.jetstack.io
helm upgrade --install cert-manager jetstack/cert-manager \
  --namespace cert-manager \
  --create-namespace \
  --version v1.13.0 \
  --set installCRDs=true

# ── 10. Apply ClusterIssuer for Let's Encrypt ─────────
kubectl apply -f - <<EOF
apiVersion: cert-manager.io/v1
kind: ClusterIssuer
metadata:
  name: letsencrypt-prod
spec:
  acme:
    server: https://acme-v02.api.letsencrypt.org/directory
    email: devops@example.com
    privateKeySecretRef:
      name: letsencrypt-prod
    solvers:
    - http01:
        ingress:
          class: nginx
EOF

echo "✅ AKS cluster setup complete!"
echo "Cluster: $CLUSTER_NAME"
echo "ACR: $ACR_NAME.azurecr.io"
kubectl get nodes
