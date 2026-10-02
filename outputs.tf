output "alb_dns_name" {
    value = module.load_balancer.alb_dns_name
}

output "certificate_arn" {
    value = module.route53.certificate_arn
}

output "instance_id" {
    value = module.ec2.instance_id
}
