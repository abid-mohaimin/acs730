# Assignment 2 targets.
#
# THE TAG CONTRACT (decided in Phase 1, never changed afterwards):
#
#   Assignment = a2          what the dynamic inventory filters on
#   Role       = web         converge-on-boot servers, the group Ansible configures
#   Role       = golden      launched from the Packer AMI, never configured by Ansible
#   Name       = a2-web-N    what Ansible calls the host, so no instance id or IP
#                            ever appears in inventory output or evidence
#
# Ansible reaches the instances over SSM, so there is no key pair and no
# port 22 anywhere in this file.

# Stock Amazon Linux 2023. Read from AWS's public SSM parameter so the
# AMI id is never written into the repository and is always current.
data "aws_ssm_parameter" "al2023" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64"
}

resource "aws_security_group" "web" {
  name        = "acs730-a2-web"
  description = "ACS730 Assignment 2 web servers, port 80 in only"

  # Deliberately no port 22 rule. Ansible arrives over Session Manager,
  # which is an outbound HTTPS connection started by the SSM agent.
  ingress {
    description = "HTTP from anywhere"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  # Outbound is needed for the SSM agent, dnf, and the S3 transfer bucket.
  egress {
    description = "All outbound"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = { Name = "acs730-a2-web-sg" }
}

locals {
  # Both instance types share everything except AMI and tags.
  common_instance = {
    instance_type        = var.instance_type
    iam_instance_profile = "LabInstanceProfile"
  }
}

# Converge-on-boot path: stock AMI, no user_data, configured by Ansible.
resource "aws_instance" "web" {
  count = var.web_count

  ami                    = data.aws_ssm_parameter.al2023.value
  instance_type          = local.common_instance.instance_type
  vpc_security_group_ids = [aws_security_group.web.id]

  # The Academy's pre-made profile. It is what lets the SSM agent
  # register, and the reason no inbound port is needed.
  iam_instance_profile = local.common_instance.iam_instance_profile

  # IMDSv2 only, carried over from Assignment 1.
  metadata_options {
    http_tokens   = "required"
    http_endpoint = "enabled"
  }

  tags = {
    Name = "a2-web-${count.index + 1}"
    Role = "web"
  }
}

# Golden-AMI path: only exists when golden_ami_id is set (Task 6).
# Role=golden keeps it out of the role_web group, so the playbook never
# touches it and its boot-to-ready time is the AMI's alone.
resource "aws_instance" "golden" {
  count = var.golden_ami_id == "" ? 0 : 1

  ami                    = var.golden_ami_id
  instance_type          = local.common_instance.instance_type
  vpc_security_group_ids = [aws_security_group.web.id]
  iam_instance_profile   = local.common_instance.iam_instance_profile

  metadata_options {
    http_tokens   = "required"
    http_endpoint = "enabled"
  }

  tags = {
    Name = "a2-golden-1"
    Role = "golden"
  }
}
