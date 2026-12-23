output "page_url" {
  description = "Open this to use the page."
  value       = local.page_url
}

output "saml_acs_url" {
  description = "ACS URL for the SAML app in your identity provider."
  value       = "${local.cognito_domain}/saml2/idpresponse"
}

output "saml_entity_id" {
  description = "Entity ID for the SAML app in your identity provider."
  value       = "urn:amazon:cognito:sp:${aws_cognito_user_pool.page.id}"
}

output "saml_start_url" {
  description = "Start URL (RelayState) for an app launcher tile. Only set when allow_idp_initiated is true."
  value = local.use_saml && var.allow_idp_initiated ? join("&", [
    "identity_provider=${var.saml_provider_name}",
    "client_id=${aws_cognito_user_pool_client.page.id}",
    "redirect_uri=${local.page_url}",
    "response_type=code",
    "scope=openid+email",
  ]) : null
}

output "user_pool_id" {
  description = "Cognito user pool, for adding users when you are not using SAML."
  value       = aws_cognito_user_pool.page.id
}
