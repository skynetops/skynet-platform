terraform {
  required_version = ">= 1.5"
  required_providers {
    tailscale = {
      source  = "tailscale/tailscale"
      version = "~> 0.30"
    }
  }
}

# Auth via env: TAILSCALE_OAUTH_CLIENT_ID + TAILSCALE_OAUTH_CLIENT_SECRET
# (or TAILSCALE_API_KEY). tailnet defaults to the credential's own tailnet.
provider "tailscale" {}

variable "admin_email" {
  type        = string
  description = "Tailnet owner/admin login, used as tag owner."
}

# DANGER: tailscale_acl REPLACES the whole tailnet policy. With
# overwrite_existing_content = false the provider refuses to clobber a policy
# that was edited by hand, so review `terraform plan` and import first.
resource "tailscale_acl" "this" {
  overwrite_existing_content = false
  acl = jsonencode({
    tagOwners = {
      "tag:k8s-operator" = [var.admin_email]
      "tag:k8s"          = ["tag:k8s-operator"]
    }
    grants = [
      { src = ["*"], dst = ["*"], ip = ["*"] },
    ]
    ssh = [
      {
        action = "check"
        src    = ["autogroup:member"]
        dst    = ["autogroup:self"]
        users  = ["autogroup:nonroot", "root"]
      },
    ]
  })
}

resource "tailscale_dns_preferences" "this" {
  magic_dns = true
}

# Credentials for the in-cluster Tailscale operator.
resource "tailscale_oauth_client" "k8s_operator" {
  description = "k8s operator (skynet-platform)"
  scopes      = ["devices:core", "auth_keys"]
  tags        = ["tag:k8s-operator"]
  depends_on  = [tailscale_acl.this]
}

output "operator_client_id" {
  value = tailscale_oauth_client.k8s_operator.id
}

output "operator_client_secret" {
  value     = tailscale_oauth_client.k8s_operator.key
  sensitive = true
}
