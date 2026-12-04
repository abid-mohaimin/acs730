variable "aws_region" {
  description = "Region for everything. Must match the SSM transfer bucket's region."
  type        = string
  default     = "us-east-1"
}

variable "owner" {
  description = "Seneca username, tagged onto every resource."
  type        = string
  default     = "maamohaimin"
}

variable "web_count" {
  description = "How many converge-on-boot web servers. Two proves the inventory is dynamic."
  type        = number
  default     = 2

  validation {
    condition     = var.web_count >= 1 && var.web_count <= 3
    error_message = "web_count must be between 1 and 3. The term budget is fixed."
  }
}

variable "instance_type" {
  description = "Instance type for every instance, web and golden alike, so the timings compare like with like."
  type        = string
  default     = "t3.micro"
}

variable "golden_ami_id" {
  description = "Golden AMI from Packer. Empty means no golden instance (Phases 1 to 5). Set only for the Task 6 timing."
  type        = string
  default     = ""

  validation {
    condition     = var.golden_ami_id == "" || can(regex("^ami-[0-9a-f]{8,17}$", var.golden_ami_id))
    error_message = "golden_ami_id must be empty or a real AMI id (ami-...)."
  }
}
