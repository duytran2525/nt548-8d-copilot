data "aws_ami" "ubuntu" {
  most_recent = true
  owners      = ["099720109477"]
  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd-gp3/ubuntu-noble-24.04-amd64-server-*"]
  }
}

resource "aws_vpc" "demo" {
  cidr_block           = "10.54.0.0/16"
  enable_dns_hostnames = true
  tags                 = { Name = "eightd-nt548" }
}

resource "aws_subnet" "demo" {
  vpc_id     = aws_vpc.demo.id
  cidr_block = "10.54.8.0/24"
  tags       = { Name = "eightd-nt548" }
}

resource "aws_internet_gateway" "demo" {
  vpc_id = aws_vpc.demo.id
}

resource "aws_route_table" "demo" {
  vpc_id = aws_vpc.demo.id
  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.demo.id
  }
}

resource "aws_route_table_association" "demo" {
  subnet_id      = aws_subnet.demo.id
  route_table_id = aws_route_table.demo.id
}

resource "aws_security_group" "demo" {
  name_prefix = "eightd-nt548-"
  description = "Access to the demo is through an SSH tunnel from the operator"
  vpc_id      = aws_vpc.demo.id

  ingress {
    description = "Operator SSH and tunnel"
    protocol    = "tcp"
    from_port   = 22
    to_port     = 22
    cidr_blocks = [var.operator_cidr]
  }

  egress {
    description = "Signed Ubuntu packages"
    protocol    = "tcp"
    from_port   = 80
    to_port     = 80
    cidr_blocks = ["0.0.0.0/0"]
  }
  egress {
    description = "HTTPS access to GitHub, image registries and SSM"
    protocol    = "tcp"
    from_port   = 443
    to_port     = 443
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_key_pair" "operator" {
  key_name_prefix = "eightd-nt548-"
  public_key      = var.ssh_public_key
}

resource "aws_iam_role" "node" {
  count       = var.academy_lab ? 0 : 1
  name_prefix = "eightd-nt548-node-"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "ssm" {
  count      = var.academy_lab ? 0 : 1
  role       = aws_iam_role.node[0].name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "node" {
  count       = var.academy_lab ? 0 : 1
  name_prefix = "eightd-nt548-"
  role        = aws_iam_role.node[0].name
}

data "aws_iam_instance_profile" "academy" {
  count = var.academy_lab ? 1 : 0
  name  = "LabInstanceProfile"
}

resource "aws_instance" "demo" {
  ami                         = data.aws_ami.ubuntu.id
  instance_type               = var.instance_type
  subnet_id                   = aws_subnet.demo.id
  associate_public_ip_address = true
  vpc_security_group_ids      = [aws_security_group.demo.id]
  key_name                    = aws_key_pair.operator.key_name
  iam_instance_profile        = var.academy_lab ? data.aws_iam_instance_profile.academy[0].name : aws_iam_instance_profile.node[0].name

  dynamic "credit_specification" {
    for_each = var.academy_lab && startswith(var.instance_type, "t3") ? [1] : []
    content {
      cpu_credits = "standard"
    }
  }
  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }
  root_block_device {
    encrypted   = true
    volume_size = 30
    volume_type = "gp3"
  }

  depends_on = [aws_route_table_association.demo]
  tags       = { Name = "eightd-nt548-k3s", Course = "NT548.R12" }
}

locals {
  github_deploy_enabled = !var.academy_lab && var.github_oidc_provider_arn != null && var.github_oidc_subject != null
}

resource "aws_ssm_document" "smoke" {
  count         = var.academy_lab ? 0 : 1
  name          = "eightd-nt548-release-smoke"
  document_type = "Command"
  content = jsonencode({
    schemaVersion = "2.2"
    description   = "Check the Argo CD revision and 8D report on the demo instance"
    parameters = {
      ExpectedRevision = {
        type           = "String"
        allowedPattern = "^[0-9a-f]{40}$"
      }
    }
    mainSteps = [{
      action = "aws:runShellScript"
      name   = "RunEightDSmoke"
      inputs = {
        timeoutSeconds = "400"
        runCommand     = ["/usr/bin/python3 /usr/local/lib/eightd/cloud-smoke.py '{{ ExpectedRevision }}'"]
      }
    }]
  })
}

resource "aws_iam_role" "github_deploy" {
  count       = local.github_deploy_enabled ? 1 : 0
  name_prefix = "eightd-nt548-ci-"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Federated = var.github_oidc_provider_arn }
      Action    = "sts:AssumeRoleWithWebIdentity"
      Condition = {
        StringEquals = {
          "token.actions.githubusercontent.com:aud" = "sts.amazonaws.com"
          "token.actions.githubusercontent.com:sub" = var.github_oidc_subject
        }
      }
    }]
  })
}

resource "aws_iam_role_policy" "smoke" {
  count = local.github_deploy_enabled ? 1 : 0
  name  = "eightd-release-smoke"
  role  = aws_iam_role.github_deploy[0].name
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["ssm:SendCommand"]
        Resource = [aws_ssm_document.smoke[0].arn, aws_instance.demo.arn]
      },
      {
        Effect   = "Allow"
        Action   = ["ssm:GetCommandInvocation"]
        Resource = "*"
      }
    ]
  })
}

moved {
  from = aws_iam_role.node
  to   = aws_iam_role.node[0]
}

moved {
  from = aws_iam_role_policy_attachment.ssm
  to   = aws_iam_role_policy_attachment.ssm[0]
}

moved {
  from = aws_iam_instance_profile.node
  to   = aws_iam_instance_profile.node[0]
}

moved {
  from = aws_ssm_document.smoke
  to   = aws_ssm_document.smoke[0]
}
