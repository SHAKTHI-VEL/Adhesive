locals {
  # Single source of truth for the routing table (plan.md section 5).
  # Apps without `priority` are served by the listener's default action.
  apps = {
    grafana       = { port = 3000, health = "/grafana/api/health", priority = 10, path = "/grafana" }
    prometheus    = { port = 9090, health = "/prometheus/-/ready", priority = 20, path = "/prometheus" }
    alertmanager  = { port = 9093, health = "/alertmanager/-/ready", priority = 30, path = "/alertmanager" }
    kibana        = { port = 5601, health = "/kibana/api/status", priority = 40, path = "/kibana" }
    airflow       = { port = 8080, health = "/airflow/api/v2/monitor/health", priority = 50, path = "/airflow" }
    spark-history = { port = 18080, health = "/spark-history/", priority = 60, path = "/spark-history" }
    kafka-ui      = { port = 8080, health = "/kafka-ui/actuator/health", priority = 70, path = "/kafka-ui" }
    openmetadata  = { port = 8585, health = "/", priority = null, path = null }
  }

  routed_apps = { for name, app in local.apps : name => app if app.priority != null }

  # Ports the ALB must reach on pods (deduplicated).
  app_ports = toset([for app in local.apps : tostring(app.port)])
}

resource "aws_security_group" "alb" {
  name        = "gop-alb"
  description = "Ingress to the shared ALB"
  vpc_id      = module.vpc.vpc_id
}

resource "aws_vpc_security_group_ingress_rule" "alb_http" {
  for_each = toset(var.allowed_cidrs)

  security_group_id = aws_security_group.alb.id
  description       = "HTTP from allowed CIDR"
  cidr_ipv4         = each.value
  from_port         = 80
  to_port           = 80
  ip_protocol       = "tcp"
}

resource "aws_vpc_security_group_egress_rule" "alb_to_vpc" {
  security_group_id = aws_security_group.alb.id
  description       = "ALB to targets inside the VPC"
  cidr_ipv4         = var.vpc_cidr
  ip_protocol       = "-1"
}

# TargetGroupBindings deliberately omit `networking`, so the load balancer
# controller does not manage security groups; these rules are the single place
# that lets the ALB reach pod ports.
resource "aws_vpc_security_group_ingress_rule" "nodes_from_alb" {
  for_each = local.app_ports

  security_group_id            = module.eks.node_security_group_id
  description                  = "ALB to app port ${each.value}"
  referenced_security_group_id = aws_security_group.alb.id
  from_port                    = tonumber(each.value)
  to_port                      = tonumber(each.value)
  ip_protocol                  = "tcp"
}

resource "aws_lb" "main" {
  name               = "gop-alb"
  load_balancer_type = "application"
  internal           = false
  security_groups    = [aws_security_group.alb.id]
  subnets            = module.vpc.public_subnets

  enable_deletion_protection = false
}

resource "aws_lb_target_group" "app" {
  for_each = local.apps

  name                 = "gop-${each.key}"
  port                 = each.value.port
  protocol             = "HTTP"
  target_type          = "ip"
  vpc_id               = module.vpc.vpc_id
  deregistration_delay = 10

  health_check {
    path     = each.value.health
    matcher  = "200-399"
    interval = 15
    timeout  = 5
  }
}

resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.main.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.app["openmetadata"].arn
  }
}

resource "aws_lb_listener_rule" "app" {
  for_each = local.routed_apps

  listener_arn = aws_lb_listener.http.arn
  priority     = each.value.priority

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.app[each.key].arn
  }

  condition {
    path_pattern {
      values = [each.value.path, "${each.value.path}/*"]
    }
  }
}
