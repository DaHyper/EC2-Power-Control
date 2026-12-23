variable "region" {
  description = "AWS region your instances run in."
  type        = string
  default     = "us-east-1"
}

variable "name" {
  description = "Name used for every resource this creates."
  type        = string
  default     = "ec2-power-control"

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,38}[a-z0-9]$", var.name)) && !can(regex("aws|amazon|cognito", var.name))
    error_message = "Use 3-40 lowercase letters, digits and hyphens, without the words aws, amazon or cognito (Cognito rejects them)."
  }
}

variable "page_title" {
  description = "Heading shown on the page."
  type        = string
  default     = "EC2 VMs"
}

variable "allowed_emails" {
  description = "Emails allowed to use the page. Anyone else who signs in is refused."
  type        = list(string)

  validation {
    condition     = length(var.allowed_emails) > 0 && alltrue([for e in var.allowed_emails : can(regex("^[^@, ]+@[^@, ]+$", e))])
    error_message = "Give at least one email, each in the form name@example.com."
  }
}

variable "tag_key" {
  description = "Instances with this tag set to \"true\" appear on the page and can be started and stopped."
  type        = string
  default     = "PowerControl"
}

variable "instance_ids" {
  description = "Optional: existing instances for Terraform to tag. Leave empty to tag them yourself."
  type        = set(string)
  default     = []
}

variable "saml_metadata_file" {
  description = "Path to your identity provider's SAML metadata XML. Leave null for the first apply, or to use Cognito users instead of SAML."
  type        = string
  default     = null
}

variable "saml_provider_name" {
  description = "Name for the SAML provider in Cognito."
  type        = string
  default     = "GoogleWorkspace"
}

variable "allow_idp_initiated" {
  description = "Allow sign-in to start from an app launcher tile (IdP-initiated SAML)."
  type        = bool
  default     = false
}

variable "log_retention_days" {
  description = "How long to keep logs, including the record of who started and stopped what."
  type        = number
  default     = 90
}
