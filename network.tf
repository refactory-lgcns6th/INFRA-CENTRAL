# 중앙 VPC
# - 퍼블릭 서브넷: 수집 배치(Fargate, 공인 IP로 바로 밖에 나감)
# - 프라이빗 서브넷: RDS
# - NAT 없음(비용). 배포 API Lambda는 VPC 밖에 둔다.
module "vpc" {
  source  = "terraform-aws-modules/vpc/aws"
  version = "~> 5.16"

  name = local.name
  cidr = var.vpc_cidr
  azs  = var.azs

  public_subnets   = [for i, _ in var.azs : cidrsubnet(var.vpc_cidr, 8, i)]
  database_subnets = [for i, _ in var.azs : cidrsubnet(var.vpc_cidr, 8, i + 10)]

  create_database_subnet_group       = true
  create_database_subnet_route_table = true

  enable_nat_gateway   = false
  enable_dns_hostnames = true
  enable_dns_support   = true
}

resource "aws_security_group" "collector" {
  name        = "${local.name}-collector"
  description = "Collector batch (Fargate): outbound only"
  vpc_id      = module.vpc.vpc_id

  egress {
    description = "HTTPS to public APIs, homepages, AWS APIs"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_security_group" "db" {
  count = var.enable_central_db ? 1 : 0

  name        = "${local.name}-db"
  description = "Central PostgreSQL: only from collector batch"
  vpc_id      = module.vpc.vpc_id

  ingress {
    description     = "PostgreSQL from collector"
    from_port       = 5432
    to_port         = 5432
    protocol        = "tcp"
    security_groups = [aws_security_group.collector.id]
  }
}
