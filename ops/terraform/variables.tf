variable "region" {
  type        = string
  description = "AWS region authorized for the isolated demo."
}

variable "academy_lab" {
  type        = bool
  default     = false
  description = "Reuse the AWS Academy instance profile and omit IAM and SSM resources the lab does not grant."
}

variable "instance_type" {
  type        = string
  default     = "t3.large"
  description = "Single amd64 demo node. Review instance cost and memory before apply."
}

variable "ssh_public_key" {
  type        = string
  description = "Public key only, used by the Ansible control host."
}

variable "operator_cidr" {
  type        = string
  description = "Single trusted IPv4 address for SSH and tunnel access, written as /32."

  validation {
    condition     = can(cidrnetmask(var.operator_cidr)) && endswith(var.operator_cidr, "/32")
    error_message = "Set operator_cidr to a single IPv4 address with /32."
  }
}

variable "github_oidc_provider_arn" {
  type        = string
  default     = null
  description = "Existing GitHub Actions IAM OIDC identity provider ARN, when cloud CI is enabled."
}

variable "github_oidc_subject" {
  type        = string
  default     = null
  description = "Exact OIDC sub claim for the approved repo and deployment environment."

  validation {
    condition     = var.github_oidc_subject == null ? true : !strcontains(var.github_oidc_subject, "*")
    error_message = "Use the exact OIDC subject for your repository and environment."
  }
}
