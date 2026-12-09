# =============================================================================
# outputs.tf — Datos útiles tras el apply (no contienen secretos)
# =============================================================================

output "instance_id" {
  description = "ID de la instancia EC2 all-in-one"
  value       = aws_instance.eft.id
}

output "public_ip" {
  description = "IP pública (cambia si el Learner Lab se reinicia)"
  value       = aws_instance.eft.public_ip
}

output "grafana_url" {
  description = "Dashboards de Grafana (solo accesible desde la IP del estudiante)"
  value       = "http://${aws_instance.eft.public_ip}:3000"
}

output "prometheus_url" {
  description = "Interfaz de Prometheus (Status > Targets)"
  value       = "http://${aws_instance.eft.public_ip}:9090"
}

output "haproxy_stats_url" {
  description = "Estadísticas de HAProxy"
  value       = "http://${aws_instance.eft.public_ip}:8404/stats"
}

output "ssh" {
  description = "Conexión SSH con la llave del Learner Lab (labsuser.pem queda fuera del repositorio)"
  value       = "ssh -i labsuser.pem ec2-user@${aws_instance.eft.public_ip}"
}

output "log_group" {
  description = "Log Group centralizado"
  value       = aws_cloudwatch_log_group.plataformas.name
}
