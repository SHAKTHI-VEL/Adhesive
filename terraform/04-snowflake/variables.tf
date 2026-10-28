variable "region" {
  type    = string
  default = "ap-south-1"
}

variable "owner" {
  type        = string
  description = "Value for the owner tag."
}

variable "snowflake_organization_name" {
  type        = string
  description = "Snowflake organization name, the first half of the account identifier."
}

variable "snowflake_account_name" {
  type        = string
  description = "Snowflake account name, the second half of the account identifier."
}

variable "monthly_credit_quota" {
  type        = number
  default     = 20
  description = "Credits per month the resource monitor allows before suspending the warehouse."
}
