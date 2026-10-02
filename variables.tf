variable "region" {
    description = "Region aws"
    type        = string
}
variable "name_main" {
    description = "Name MAIN"
    type        = string
}
variable "vpc_id" {
    description = "ID of the VPC"
    type        = string
}
variable "instance_type" {
    description = "The type of instance to start"
    type        = string
    default     = "t3.micro"
}
variable "type_application" {
    description = "The application type currently supports only laravel"
    type        = string
    default     = "laravel"
}
variable "instance_tags" {
    description = "Additional tags for the instance"
    type        = map(string)
    default     = {}
}
variable "subnet_id" {
    description = "ID of subnet"
    type        = string
}
# NEWS
variable "engine" {
    description = "Engine of database"
    type = string
}
variable "instance_class" {
    description = "The instance type of the RDS instance"
    type = string
}
variable "allocated_storage" {
    description = "allocated storage of the RDS instance"
    type = number
}
variable "max_allocated_storage" {
    description = "MAX allocated storage of the RDS instance"
    type = number
}
variable "storage_type" {
    description = "Storage type of the RDS instance"
    type = string
}
variable "username" {
    description = "Username for the master DB user"
    type = string
}
variable "password" {
    description = "Password for the master DB user. Note that this may show up in logs, and it will be stored in the state file"
    type = string
}
variable "private_subnets" {
    description = "Private Subnets of VPC"
    type = list(string)
}
variable "type_project" {
    description = "Type of project"
    type = string
    default = "LARAVEL"
}

variable "bucket_name" {
    description = "Type of project"
    type = string
}
variable "db_port" {
    description = "Port of database"
    type = string
}

# Variables para el despliegue de Laravel
variable "domain" {
    description = "Dominio para la aplicación Laravel"
    type        = string
}

variable "git_provider" {
    description = "Git provider: github or gitlab"
    type        = string
    default     = "github"
}

variable "git_owner" {
    description = "Owner (organization/user, or group in GitLab) of the repository"
    type        = string
}

variable "git_repo" {
    description = "Repository name"
    type        = string
}

variable "git_branch" {
    description = "Branch to deploy"
    type        = string
    default     = "main"
}

variable "git_personal_access_token" {
    description = "Read-only personal access token to clone the repository. Use TF_VAR_git_personal_access_token"
    type        = string
    sensitive   = true
}

variable "db_name" {
    description = "Nombre de la base de datos a crear en RDS"
    type        = string
    default     = "cv_db_laravel"
}

variable "public_subnets" {
    description = "Public subnets for the Application Load Balancer (minimum 2 in different AZs)"
    type        = list(string)
}

variable "dns_domains" {
    description = "Domains for the ACM certificate and Route 53 records (first one is the main domain)"
    type        = list(string)
}
variable "web_acl_arn" {
    description = "ARN of the WAFv2 Web ACL to associate with the ALB"
    type        = string
}
variable "tags" {
    description = "Tags to apply to resources"
    type        = map(string)
    default     = {}
}