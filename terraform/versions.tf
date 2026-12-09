# =============================================================================
# versions.tf — Versiones de Terraform y del proveedor AWS
# Fijar versiones hace que cualquier persona obtenga el mismo plan al clonar el repo.
# =============================================================================

terraform {
  required_version = ">= 1.6.0" # Bloques import/check y funciones usadas requieren Terraform 1.6 o superior

  required_providers {
    aws = {
      source  = "hashicorp/aws" # Proveedor oficial de AWS publicado por HashiCorp
      version = "~> 5.100"      # Rama 5.x probada en la EP4; ~> impide saltar a la 6.x con cambios incompatibles
    }
  }
}

provider "aws" {
  region = var.region # us-east-1: región habilitada en AWS Academy Learner Lab

  # default_tags se aplica a todos los recursos que el proveedor crea.
  # Solo lleva la clave realmente común (Entorno); las claves que cambian por dominio
  # (CentroDeCostos, Responsable, Proyecto, Plataforma, Sucursal) van en cada recurso.
  default_tags {
    tags = {
      Entorno = var.entorno # Staging: entorno de validación preproductiva del plan de mejora
    }
  }
}
