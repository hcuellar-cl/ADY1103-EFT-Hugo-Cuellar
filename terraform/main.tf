# =============================================================================
# main.tf — Cómputo, red y Log Group del entorno de observabilidad (Andys Motors)
# Una sola EC2 t3.medium aloja el caso (8 contenedores) y el stack Prometheus/Grafana.
# =============================================================================

# -----------------------------------------------------------------------------
# Taxonomía FinOps v2: valores diferenciados según quién consume o paga el recurso.
# Entorno llega por default_tags (versions.tf); aquí van las claves que cambian por dominio.
# -----------------------------------------------------------------------------
locals {
  # Infraestructura compartida que hospeda las 6 plataformas: la absorbe TI.
  tags_core = {
    CentroDeCostos = "CC-1020-TI"         # TI paga la capacidad compartida
    Responsable    = "sre-andysmotors"    # SRE opera la instancia
    Proyecto       = "AndysMotors-Core"   # Sostiene las plataformas de negocio
    Plataforma     = "transversal"        # Sirve a web, stock, agenda, CRM, pagos y gateway
    Sucursal       = "Corporativo-Matriz" # Recurso central: la sucursal se analiza en métricas y logs, no aquí
  }

  # Control de red: el costo es de TI, pero el dueño operativo es seguridad.
  tags_red = merge(local.tags_core, { Responsable = "secops-andysmotors" })

  # Ingesta y retención de logs: principal costo variable de la observabilidad.
  tags_logs = merge(local.tags_core, { Proyecto = "AndysMotors-Observabilidad" })

  # Recursos secundarios (EBS y ENI) heredan las etiquetas de la instancia,
  # para que el costo de disco y red se sume al mismo dueño.
  tags_secundarios = merge(local.tags_core, { Name = "andys-motors-eft" })
}

# -----------------------------------------------------------------------------
# Datos de solo lectura: AMI vigente, VPC y subredes por defecto del Learner Lab
# -----------------------------------------------------------------------------
data "aws_ssm_parameter" "al2023" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64" # AMI de Amazon Linux 2023 siempre actualizada
}

data "aws_vpc" "default" {
  default = true # VPC por defecto de la cuenta del laboratorio
}

data "aws_subnets" "default" {
  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.default.id] # Solo subredes de la VPC por defecto
  }
  filter {
    name   = "availability-zone"
    values = ["us-east-1a", "us-east-1b"] # Zonas con disponibilidad estable de t3 (se evita us-east-1e)
  }
}

# -----------------------------------------------------------------------------
# Security Group: solo la IP del estudiante llega a los puertos del entorno
# -----------------------------------------------------------------------------
resource "aws_security_group" "eft" {
  name        = "andys-eft-sg" # Nombre distinto al SG de la EP4
  description = "Andys Motors EFT: acceso administrativo solo desde la IP del estudiante"
  vpc_id      = data.aws_vpc.default.id # Se crea en la VPC por defecto

  ingress {
    description = "SSH para administrar la instancia"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = [var.my_ip_cidr] # Nunca 0.0.0.0/0
  }
  ingress {
    description = "HAProxy: sitio y APIs del caso (en produccion iria detras de ALB y WAF)"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = [var.my_ip_cidr] # El simulador corre dentro de la instancia; no hace falta exponerlo a Internet
  }
  ingress {
    description = "Grafana: dashboards de Infraestructura, Negocio y Costos"
    from_port   = 3000
    to_port     = 3000
    protocol    = "tcp"
    cidr_blocks = [var.my_ip_cidr]
  }
  ingress {
    description = "Prometheus: Status - Targets y consultas PromQL"
    from_port   = 9090
    to_port     = 9090
    protocol    = "tcp"
    cidr_blocks = [var.my_ip_cidr]
  }
  ingress {
    description = "HAProxy: pagina de estadisticas y /metrics"
    from_port   = 8404
    to_port     = 8404
    protocol    = "tcp"
    cidr_blocks = [var.my_ip_cidr]
  }
  # 8081-8086 (plataformas) y 9100 (node_exporter) NO se abren: Prometheus los consulta desde dentro.

  egress {
    description = "Salida a Internet: paquetes, imagenes Docker y APIs de AWS"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"          # Todos los protocolos
    cidr_blocks = ["0.0.0.0/0"] # Necesario para dnf, Docker Hub, GitHub y CloudWatch
  }

  tags = merge(local.tags_red, { Name = "andys-eft-sg" })
}

# -----------------------------------------------------------------------------
# Instancia EC2 all-in-one
# -----------------------------------------------------------------------------
resource "aws_instance" "eft" {
  ami                    = data.aws_ssm_parameter.al2023.value # Amazon Linux 2023 vigente
  instance_type          = var.instance_type                   # t3.medium (ver variables.tf)
  subnet_id              = data.aws_subnets.default.ids[0]     # Primera subred por defecto en us-east-1a/b
  vpc_security_group_ids = [aws_security_group.eft.id]         # SG restringido a la IP del estudiante
  key_name               = "vockey"                            # Par de llaves que entrega el Learner Lab
  iam_instance_profile   = "LabInstanceProfile"                # Rol existente: el laboratorio no permite crear roles IAM

  # IMDSv2 obligatorio y salto 2: los contenedores (Grafana con el datasource CloudWatch)
  # necesitan un salto extra de red para obtener las credenciales temporales del rol.
  metadata_options {
    http_endpoint               = "enabled"  # Servicio de metadatos activo
    http_tokens                 = "required" # Solo IMDSv2 (con token)
    http_put_response_hop_limit = 2          # Instancia (1) + red bridge de Docker (2)
  }

  root_block_device {
    volume_type           = "gp3"                  # gp3: más barato que gp2 a igual rendimiento base
    volume_size           = 20                     # 20 GiB: imágenes Docker + TSDB de Prometheus (tope 2 GB)
    encrypted             = true                   # Cifrado en reposo con la llave administrada por AWS
    delete_on_termination = true                   # El volumen no queda huérfano al terminar la instancia
    tags                  = local.tags_secundarios # Recurso secundario etiquetado igual que la instancia
  }

  # Script de arranque: Docker, CloudWatch Agent, despliegue del caso y rotación de logs.
  user_data = templatefile("${path.module}/bootstrap.sh.tftpl", {
    log_group      = var.log_group_name                                         # Destino de los 6 archivos de log
    cwagent_config = file("${path.module}/../cloudwatch/cwagent-config.json")   # Configuración versionada del agente
    logrotate_conf = file("${path.module}/../monitoring/logrotate-andysmotors") # Rotación local de /var/log/andysmotors
  })
  user_data_replace_on_change = false # Cambiar el script no recrea la instancia (evita perder la TSDB)

  tags = local.tags_secundarios
}

# La ENI primaria se crea junto con la instancia y no hereda sus etiquetas:
# se etiqueta clave por clave para que el inventario no tenga recursos huérfanos.
resource "aws_ec2_tag" "eni_primaria" {
  for_each    = merge(local.tags_secundarios, { Entorno = var.entorno }) # default_tags no aplica a aws_ec2_tag
  resource_id = aws_instance.eft.primary_network_interface_id
  key         = each.key
  value       = each.value
}

# -----------------------------------------------------------------------------
# CloudWatch Logs: un Log Group para las seis plataformas, retención acotada
# -----------------------------------------------------------------------------
resource "aws_cloudwatch_log_group" "plataformas" {
  name              = var.log_group_name     # /andysmotors/eft/plataformas
  retention_in_days = var.log_retention_days # 14 días: un grupo que nunca expira acumula costo cada mes
  tags              = merge(local.tags_logs, { Name = var.log_group_name })
}
