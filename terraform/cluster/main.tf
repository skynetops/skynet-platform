terraform {
  required_version = ">= 1.5"
  required_providers {
    kind = {
      source  = "tehcyx/kind"
      version = "~> 0.13"
    }
  }
}

variable "cluster_name" {
  type    = string
  default = "local"
}

variable "workers" {
  type    = number
  default = 2
}

resource "kind_cluster" "this" {
  name            = var.cluster_name
  kubeconfig_path = pathexpand("~/.kube/kind-${var.cluster_name}.yaml")
  wait_for_ready  = true

  kind_config {
    kind        = "Cluster"
    api_version = "kind.x-k8s.io/v1alpha4"

    node {
      role = "control-plane"
      kubeadm_config_patches = [
        "kind: InitConfiguration\nnodeRegistration:\n  kubeletExtraArgs:\n    node-labels: \"ingress-ready=true\"\n"
      ]
      extra_port_mappings {
        container_port = 80
        host_port      = 8080
      }
      extra_port_mappings {
        container_port = 443
        host_port      = 8443
      }
    }

    dynamic "node" {
      for_each = range(var.workers)
      content {
        role = "worker"
      }
    }
  }
}

output "kubeconfig_path" {
  value = kind_cluster.this.kubeconfig_path
}
