output "id" {
  description = "ID of the example resource, or null when the component is disabled."
  value       = try(terraform_data.this[0].id, null)
}

output "name" {
  description = "The logical name passed into the component."
  value       = var.name
}

output "enabled" {
  description = "Whether the component created resources."
  value       = var.enabled
}
