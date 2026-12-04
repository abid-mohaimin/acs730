terraform {
  required_version = ">= 1.10.0"

  # Same state bucket as every lab and Assignment 1, under a key of its
  # own, so a destroy here can never touch anything else.
  backend "s3" {
    bucket       = "acs730-tfstate-072374718788"
    key          = "assignment2/terraform.tfstate"
    region       = "us-east-1"
    encrypt      = true
    use_lockfile = true
  }

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.60"
    }
  }
}

provider "aws" {
  region = var.aws_region

  # Every resource gets these, including the security group, so the
  # cleanup check can find anything this assignment left behind.
  default_tags {
    tags = {
      Project    = "acs730"
      Assignment = "a2"
      ManagedBy  = "terraform"
      Owner      = var.owner
    }
  }
}
