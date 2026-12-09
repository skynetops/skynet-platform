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

# Root app-of-apps, created via the official argocd-apps chart so no CRD is
# needed at plan time. Argo CD owns everything under gitops/apps from here on.
resource "helm_release" "root_app" {
  name       = "root"
  namespace  = "argocd"
  repository = "https://argoproj.github.io/argo-helm"
  chart      = "argocd-apps"
  version    = "2.0.10"
  depends_on = [helm_release.argocd]

  values = [yamlencode({
    applications = {
      root = {
        namespace  = "argocd"
        project    = "default"
        finalizers = ["resources-finalizer.argocd.argoproj.io"]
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
  })]

  lifecycle {
    ignore_changes = [values, version]
  }
}

# Make *.localtest.me resolve to Traefik INSIDE the cluster, so Argo CD can reach
# Dex at the same issuer URL the browser uses (http://dex.localtest.me:8080).
provider "kubernetes" {
  config_path = pathexpand(var.kubeconfig_path)
}

resource "kubernetes_config_map_v1_data" "coredns" {
  metadata {
    name      = "coredns"
    namespace = "kube-system"
  }
  force = true
  data = {
    Corefile = <<-EOT
      .:53 {
          errors
          health {
             lameduck 5s
          }
          ready
          rewrite stop name regex (.+)\.localtest\.me traefik.traefik.svc.cluster.local answer auto
          kubernetes cluster.local in-addr.arpa ip6.arpa {
             pods insecure
             fallthrough in-addr.arpa ip6.arpa
             ttl 30
          }
          prometheus :9153
          forward . /etc/resolv.conf {
             max_concurrent 1000
          }
          cache 30 {
             disable success cluster.local
             disable denial cluster.local
          }
          loop
          reload
          loadbalance
      }
    EOT
  }
}
