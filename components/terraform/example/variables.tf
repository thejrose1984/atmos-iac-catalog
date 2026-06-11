variable "name" {
  type        = string
  description = "A logical name for this example instance."
}

variable "enabled" {
  type        = bool
  description = "When false, the component creates no resources."
  default     = true
}

variable "tags" {
  type        = map(string)
  description = "Key/value tags carried through to the example output."
  default     = {}
}
