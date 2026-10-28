variable "region" {
  type        = string
  description = "AWS region for all resources."
  default     = "ap-south-1"
}

variable "owner" {
  type        = string
  description = "Value for the owner tag."
}

variable "alert_email" {
  type        = string
  description = "Email address that receives AWS Budget alerts."
}

variable "monthly_budget_usd" {
  type        = number
  description = "Monthly cost budget in USD."
  default     = 50
}
