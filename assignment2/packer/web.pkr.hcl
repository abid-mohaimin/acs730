# Task 5: golden AMI with the SAME webserver role baked in, so an instance
# launched from it serves pages at boot with no configuration step.
#
# Build from the workstation, not the pipeline:
#   cd assignment2/packer && packer init . && packer validate .
#   packer build -color=false . 2>&1 | tee ../evidence/packer-build.txt

packer {
  # Packer ships no builders of its own since 1.7. Without these, init
  # fetches nothing and validate fails with "Unknown builder type".
  required_plugins {
    amazon = {
      source  = "github.com/hashicorp/amazon"
      version = "~> 1.3"
    }
    ansible = {
      source  = "github.com/hashicorp/ansible"
      version = "~> 1.1"
    }
  }
}

# Every variable has a default: validate reads no environment, and an
# unset variable fails validation.
variable "aws_region" {
  type    = string
  default = "us-east-1"
}

variable "instance_type" {
  type    = string
  default = "t3.micro"
}

variable "ami_name_prefix" {
  type    = string
  default = "acs730-a2-web"
}

locals {
  stamp = formatdate("YYYYMMDD-hhmmss", timestamp())
  # The same tags go on the AMI and on its snapshot, so the snapshot can
  # still be found (and deleted) after the AMI is deregistered.
  image_tags = {
    Name       = "${var.ami_name_prefix}-${local.stamp}"
    Project    = "acs730"
    Assignment = "a2"
    Role       = "golden-ami"
    Owner      = "maamohaimin"
  }
}

source "amazon-ebs" "web" {
  region        = var.aws_region
  instance_type = var.instance_type
  ami_name      = "${var.ami_name_prefix}-${local.stamp}"

  # A filter, not a data source: it resolves at BUILD time, so validate
  # stays offline. Same family as the stock AMI Terraform launches.
  source_ami_filter {
    filters = {
      name                = "al2023-ami-2023.*-kernel-6.1-x86_64"
      virtualization-type = "hvm"
      root-device-type    = "ebs"
    }
    owners      = ["amazon"]
    most_recent = true
  }

  # No port 22, even for the build. Packer's SSH is tunnelled through
  # Session Manager, which LabInstanceProfile allows, and the builder uses
  # the existing port-80-only group instead of creating its own (Packer's
  # default temporary group opens 22 to 0.0.0.0/0). The temporary key
  # pair Packer generates is deleted at the end of the build.
  communicator         = "ssh"
  ssh_username         = "ec2-user"
  ssh_interface        = "session_manager"
  iam_instance_profile = "LabInstanceProfile"
  security_group_filter {
    filters = {
      "tag:Name" = "acs730-a2-web-sg"
    }
  }

  # IMDSv2 for the builder. Not baked into the AMI with imds_support:
  # that needs ec2:ModifyImageAttribute, which the Academy's service
  # control policy denies. Terraform enforces IMDSv2 at launch instead.
  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  # The builder deliberately does NOT carry Assignment=a2, or the dynamic
  # inventory would pick it up while it runs.
  run_tags = {
    Name    = "a2-packer-builder"
    Project = "acs730"
    Purpose = "packer-build"
  }

  tags          = local.image_tags
  snapshot_tags = local.image_tags
}

build {
  name    = "a2-golden-web"
  sources = ["source.amazon-ebs.web"]

  # The same role the pipeline converges with, unchanged. Only the build
  # tag differs, overridden from defaults/ via --extra-vars.
  provisioner "ansible" {
    playbook_file = "${path.root}/../ansible/site.yml"
    user          = "ec2-user"

    # The page shows this name instead of Packer's "default".
    host_alias = "a2-golden-ami"

    # Packer's own SSM tunnel accepts only one connection, which Packer
    # itself is using. So Ansible skips Packer's adapter (use_proxy=false)
    # and opens its OWN SSM session for SSH through a ProxyCommand. This is
    # HashiCorp's documented Session Manager pattern. The host joins
    # role_web because that is the group site.yml targets. In a heredoc
    # HCL leaves backslashes alone, so the quoting below is literal.
    use_proxy               = false
    inventory_file_template = <<-EOT
      [role_web]
      {{ .HostAlias }} ansible_host={{ .ID }} ansible_user={{ .User }} ansible_ssh_common_args='-o StrictHostKeyChecking=no -o ProxyCommand="sh -c \"aws ssm start-session --target %h --document-name AWS-StartSSHSession --parameters portNumber=%p\""'
    EOT

    # The aws CLI in the ProxyCommand must use the build region, or SSM
    # answers TargetNotConnected.
    ansible_env_vars = [
      "ANSIBLE_HOST_KEY_CHECKING=False",
      "AWS_DEFAULT_REGION=${var.aws_region}"
    ]

    extra_arguments = [
      "--scp-extra-args", "'-O'",
      "--extra-vars", "webserver_build_tag=golden-ami"
    ]
  }

  # Ignored by git (see .gitignore); read by Phase 6 to find the AMI id.
  post-processor "manifest" {
    output     = "packer-manifest.json"
    strip_path = true
  }
}
