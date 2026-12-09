terraform {
  required_version = ">= 1.5"
  required_providers {
    github = {
      source  = "integrations/github"
      version = "~> 6.13"
    }
  }
}

variable "owner" {
  type    = string
  default = "skynetops"
}

variable "repo_name" {
  type    = string
  default = "skynet-platform"
}

# Org-wide settings/teams need a token with admin:org. Off by default.
variable "manage_org" {
  type    = bool
  default = false
}

variable "billing_email" {
  type    = string
  default = null
}

# Token comes from GITHUB_TOKEN (e.g. `export GITHUB_TOKEN=$(gh auth token)`).
provider "github" {
  owner = var.owner
}

# Public on purpose (portfolio repo). Vulnerability alerts are enabled by the
# github_repository_vulnerability_alerts resource below.
#trivy:ignore:GIT-0001
#trivy:ignore:GIT-0003
resource "github_repository" "platform" {
  name                        = var.repo_name
  description                 = "Local-first Kubernetes platform: Terraform + Argo CD + Kargo + Sealed Secrets + Dex OIDC"
  visibility                  = "public"
  topics                      = ["kubernetes", "gitops", "argocd", "kargo", "terraform", "platform-engineering"]
  has_issues                  = true
  has_wiki                    = false
  has_projects                = false
  delete_branch_on_merge      = true
  allow_squash_merge          = true
  allow_merge_commit          = false
  allow_rebase_merge          = false
  squash_merge_commit_title   = "PR_TITLE"
  squash_merge_commit_message = "PR_BODY"
  auto_init                   = false

  security_and_analysis {
    secret_scanning {
      status = "enabled"
    }
    secret_scanning_push_protection {
      status = "enabled"
    }
  }

  lifecycle {
    prevent_destroy = true
  }
}

resource "github_repository_vulnerability_alerts" "platform" {
  repository = github_repository.platform.name
  enabled    = true
}

resource "github_repository_ruleset" "main" {
  name        = "protect-main"
  repository  = github_repository.platform.name
  target      = "branch"
  enforcement = "active"

  conditions {
    ref_name {
      include = ["~DEFAULT_BRANCH"]
      exclude = []
    }
  }

  rules {
    deletion                = true
    non_fast_forward        = true
    required_linear_history = true

    pull_request {
      required_approving_review_count = 0 # solo maintainer; PR + checks still required
      dismiss_stale_reviews_on_push   = true
    }
  }

  # Repo owner can bypass in emergencies (e.g. first push of the scaffold).
  bypass_actors {
    actor_id    = 5 # RepositoryRole: admin
    actor_type  = "RepositoryRole"
    bypass_mode = "always"
  }
}

resource "github_actions_repository_permissions" "platform" {
  repository      = github_repository.platform.name
  enabled         = true
  allowed_actions = "selected"

  allowed_actions_config {
    github_owned_allowed = true
    verified_allowed     = false
    patterns_allowed     = []
  }
}

# ---- Optional org layer (requires admin:org token) ----
resource "github_organization_settings" "org" {
  count         = var.manage_org ? 1 : 0
  billing_email = var.billing_email

  default_repository_permission                                = "read"
  members_can_create_repositories                              = false
  web_commit_signoff_required                                  = false
  advanced_security_enabled_for_new_repositories               = false
  dependabot_alerts_enabled_for_new_repositories               = true
  secret_scanning_enabled_for_new_repositories                 = true
  secret_scanning_push_protection_enabled_for_new_repositories = true
}

resource "github_team" "maintainers" {
  count       = var.manage_org ? 1 : 0
  name        = "maintainers"
  description = "Platform maintainers"
  privacy     = "closed"
}

output "repo_url" {
  value = github_repository.platform.html_url
}
