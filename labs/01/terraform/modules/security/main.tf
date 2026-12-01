variable "name" {
  type = string
}

variable "vpc_id" {
  type = string
}

variable "operator_cidr" {
  type = string
}

resource "aws_default_security_group" "lab" {
  vpc_id  = var.vpc_id
  ingress = []
  egress  = []
  tags    = { Name = "${var.name}-default" }
}

resource "aws_security_group" "ec2" {
  for_each    = toset(["public", "private"])
  name        = "${var.name}-${each.key}"
  description = "Access policy for the ${each.key} NT548 instance"
  vpc_id      = var.vpc_id
  tags        = { Name = "${var.name}-${each.key}" }
}

resource "aws_vpc_security_group_ingress_rule" "operator" {
  security_group_id = aws_security_group.ec2["public"].id
  description       = "SSH from the single operator address"
  cidr_ipv4         = var.operator_cidr
  ip_protocol       = "tcp"
  from_port         = 22
  to_port           = 22
}

resource "aws_vpc_security_group_ingress_rule" "bastion" {
  security_group_id            = aws_security_group.ec2["private"].id
  referenced_security_group_id = aws_security_group.ec2["public"].id
  description                  = "SSH from the public instance only"
  ip_protocol                  = "tcp"
  from_port                    = 22
  to_port                      = 22
}

resource "aws_vpc_security_group_egress_rule" "https" {
  for_each          = aws_security_group.ec2
  security_group_id = each.value.id
  description       = "HTTPS for updates and Systems Manager"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
}

resource "aws_vpc_security_group_egress_rule" "bastion_ssh" {
  security_group_id            = aws_security_group.ec2["public"].id
  referenced_security_group_id = aws_security_group.ec2["private"].id
  description                  = "SSH from bastion to the private EC2 instance"
  ip_protocol                  = "tcp"
  from_port                    = 22
  to_port                      = 22
}

output "default_security_group_id" {
  value = aws_default_security_group.lab.id
}

output "security_groups" {
  value = { for key, group in aws_security_group.ec2 : key => group.id }
}
