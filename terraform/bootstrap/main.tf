# Installs Argo CD once, with the SAME values file Argo CD later uses to manage
# itself (gitops/platform/argocd/values.yaml), then creates the root Application.
# After this, Argo CD owns everything, including itself; Terraform only ever
# touches the initial install.
terraform {
  required_version = ">= 1.5"
  required_providers {
    helm = {
      source  = "hashicorp/helm"
      version = "~> 3.3"
    }
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "~> 3.6"
    }
  }
}

variable "kubeconfig_path" {
  type    = string
  default = "~/.kube/kind-local.yaml"
}

variable "repo_url" {
  type    = string
  default = "https://github.com/skynetops/skynet-platform.git"
}

variable "target_revision" {
  type    = string
  default = "main"
}

# Keep in sync with gitops/apps/argocd.yaml (checked in CI).
variable "argocd_chart_version" {
  type    = string
  default = "10.20.6"
}

provider "helm" {
  kubernetes = {
    config_path = pathexpand(var.kubeconfig_path)
  }
}

provider "kubernetes" {
  config_path = pathexpand(var.kubeconfig_path)
}

resource "helm_release" "argocd" {
  name             = "argocd"
  namespace        = "argocd"
  create_namespace = true
  repository       = "https://argoproj.github.io/argo-helm"
  chart            = "argo-cd"
  version          = var.argocd_chart_version
  values           = [file("${path.module}/../../gitops/platform/argocd/values.yaml")]
  wait             = true
  timeout          = 600

  # Argo CD takes over this release after bootstrap; ignore drift it causes.
  lifecycle {
    ignore_changes = [values, version]
  }
}

resource "kubernetes_manifest" "root_app" {
  depends_on = [helm_release.argocd]
  manifest = {
    apiVersion = "argoproj.io/v1alpha1"
    kind       = "Application"
    metadata = {
      name       = "root"
      namespace  = "argocd"
      finalizers = ["resources-finalizer.argocd.argoproj.io"]
    }
    spec = {
      project = "default"
      source = {
        repoURL        = var.repo_url
        targetRevision = var.target_revision
        path           = "gitops/apps"
        directory      = { recurse = false }
      }
      destination = {
        server    = "https://kubernetes.default.svc"
        namespace = "argocd"
      }
      syncPolicy = {
        automated   = { prune = true, selfHeal = true }
        syncOptions = ["CreateNamespace=true"]
      }
    }
  }
}
