data "aws_caller_identity" "current" {}

locals {
    # user_data se renderiza aqui, por eso la URL de clonado se arma en el root
    git_repo_url = "https://${var.git_provider == "gitlab" ? "oauth2" : "x-access-token"}:${var.git_personal_access_token}@${var.git_provider == "gitlab" ? "gitlab.com" : "github.com"}/${var.git_owner}/${var.git_repo}.git"
}

module "ec2" {
    source                          = "app.terraform.io/IGHGROUP/ec2_igh/aws"
    name_main                       = var.name_main
    vpc_id                          = var.vpc_id
    instance_type                   = var.instance_type
    type_application                = var.type_application
    subnet_id                       = var.subnet_id
    project_type                    = var.type_project
    project_version                 = "latest"
    create_bucket                   = true
    associate_public_ip_address     = false
    associate_elastic_ip_address    = false
    allow_public_web_ingress        = false # solo accesible desde el ALB
    create_record                   = true
    create_alarms                   = true
    volume_size                     = 10
    volume_type                     = "gp2"
    bucket_name                     = var.bucket_name
    instance_tags                   = var.tags
    tags                            = var.tags

    # Variables para el despliegue de Laravel
    domain                          = var.domain
    git_provider                    = var.git_provider
    git_owner                       = var.git_owner
    git_repo                        = var.git_repo
    git_branch                      = var.git_branch
    git_personal_access_token       = var.git_personal_access_token
    db_name                         = var.db_name
    db_user                         = var.username
    db_password                     = var.password
    user_data                       = base64encode(templatefile("${path.root}/user_data.sh", {
        domain      = var.domain
        repo_url    = local.git_repo_url
        git_repo    = var.git_repo
        git_branch  = var.git_branch
        db_name     = var.db_name
        db_user     = var.username
        db_password = var.password
        db_host     = module.rds.address
        db_port     = var.db_port
        bucket_name = var.bucket_name
        aws_region  = var.region
        # Falla el plan si .env.prod no existe en gm_social_deploy
        env_template = file("${path.root}/.env.prod")
    }))
}

module "rds" {
    source                          = "app.terraform.io/IGHGROUP/rds_igh/aws"
    version                         = "1.1.6"
    account_id                      = data.aws_caller_identity.current.id
    name_main                       = var.name_main
    engine                          = var.engine
    private_subnets                 = var.private_subnets
    instance_class                  = var.instance_class
    allocated_storage               = var.allocated_storage
    max_allocated_storage           = var.max_allocated_storage
    storage_type                    = var.storage_type
    username                        = var.username
    password                        = var.password
    vpc_id                          = var.vpc_id
    multi_az                        = false
    publicly_accessible             = false
    allow_major_version_upgrade     = true
    auto_minor_version_upgrade      = true
    apply_immediately               = true
    copy_tags_to_snapshot           = true
    backup_retention_period         = 30
    delete_automated_backups        = false
    skip_final_snapshot             = false
    db_port                         = var.db_port
    db_name                         = var.db_name
    tags                            = var.tags
}

# ─── DNS + Certificado ACM ───────────────────────────────────────────────────

module "route53" {
    source  = "app.terraform.io/IGHGROUP/route53/aws"
    domains = var.dns_domains
    tags    = var.tags
}

# ─── Application Load Balancer ───────────────────────────────────────────────

module "load_balancer" {
    source                     = "app.terraform.io/IGHGROUP/alb_ec2_igh/aws"
    name_main                  = var.name_main
    vpc_id                     = var.vpc_id
    public_subnets             = var.public_subnets
    instance_id                = module.ec2.instance_id
    instance_security_group_id = module.ec2.id_security_group_ec2
    certificate_arn            = module.route53.certificate_arn
    web_acl_arn                = var.web_acl_arn
    tags                       = var.tags
}

# Registro A (alias al ALB) una vez creado el balanceador
module "dns" {
    source             = "app.terraform.io/IGHGROUP/route53/aws"
    domains            = var.dns_domains
    create_certificate = false
    target_type        = "alb"
    target             = module.load_balancer.alb_dns_name
    tags               = var.tags
}
