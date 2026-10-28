variable "region" {
  type    = string
  default = "ap-south-1"
}

variable "owner" {
  type        = string
  description = "Value for the owner tag."
}

variable "allowed_cidrs" {
  type        = list(string)
  description = "CIDRs allowed to reach the ALB on port 80."
}

variable "kubernetes_version" {
  type    = string
  default = "1.37"
}

variable "cluster_name" {
  type    = string
  default = "gop-poc"
}

variable "vpc_cidr" {
  type    = string
  default = "10.0.0.0/16"
}
