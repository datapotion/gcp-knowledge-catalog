variable "project_id" {
  type = string
}

variable "region" {
  type = string
}

variable "billing_account" {
  type = string
}

variable "budget_amount" {
  type        = number
  description = "Whole number in the billing account's currency."
}

variable "create_budget" {
  type = bool
}
