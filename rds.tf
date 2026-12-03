# 중앙 업체 DB (메타데이터 DB v3: vendor + 메타데이터·용어집 13개 표)
# 테이블은 CENTRAL 앱 레포의 migrations/가 만든다. 여기서는 DB 인스턴스만.
# 마스터 비밀번호는 RDS가 Secrets Manager에 만들고 돌린다(코드·state에 안 남음).
resource "aws_db_instance" "central" {
  identifier = "${local.name}-db"

  engine         = "postgres"
  engine_version = var.db_engine_version
  instance_class = var.db_instance_class

  allocated_storage     = var.db_allocated_storage
  max_allocated_storage = var.db_allocated_storage * 5
  storage_type          = "gp3"
  storage_encrypted     = true

  db_name                     = "venfit"
  username                    = "venfit_admin"
  manage_master_user_password = true

  db_subnet_group_name   = module.vpc.database_subnet_group_name
  vpc_security_group_ids = [aws_security_group.db.id]
  publicly_accessible    = false
  multi_az               = false

  backup_retention_period = 7
  backup_window           = "17:00-18:00" # UTC = 서울 02:00-03:00, 수집 배치 직전
  maintenance_window      = "sun:18:30-sun:19:30"

  deletion_protection       = var.db_deletion_protection
  skip_final_snapshot       = false
  final_snapshot_identifier = "${local.name}-db-final"
  copy_tags_to_snapshot     = true

  auto_minor_version_upgrade   = true
  performance_insights_enabled = false
}
