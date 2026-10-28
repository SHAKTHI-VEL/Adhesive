variable "region" {
  type    = string
  default = "ap-south-1"
}

variable "owner" {
  type        = string
  description = "Value for the owner tag."
}

variable "state_bucket" {
  type    = string
  default = "gop-tfstate-759945100734-ap-south-1"
}
