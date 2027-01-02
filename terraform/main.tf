# Proyecto 5 GRS - Persona 2: aprovisionamiento con Terraform
# Crea los 4 nodos del cluster (mismos nombres, red, etiquetas e IPs que usa
# ansible/inventory/hosts.yml), construyendo las imagenes desde docker/Dockerfile.*
# Los nodos arrancan con sshd (CMD de los Dockerfile), asi que Ansible llega por SSH.
# IMPORTANTE: no levantar a la vez con docker compose (los nombres chocan).

terraform {
  required_providers {
    docker = {
      source  = "kreuzwerker/docker"
      version = "~> 3.0"
    }
  }
}

provider "docker" {}

# Mapa de nodos: nombre -> imagen, IP fija y etiquetas.
# Las IPs coinciden con ansible/inventory/hosts.yml (Linux). En Mac se usa
# ansible/inventory/hosts_mac.yml con los puertos publicados.
# Para anadir un nodo basta con anadir una linea aqui.
locals {
  nodes = {
    "web-ubuntu-01" = { os = "ubuntu", ip = "172.18.0.3", ssh_port = 2203, role = "web", env = "prod" }
    "db-ubuntu-01"  = { os = "ubuntu", ip = "172.18.0.5", ssh_port = 2205, role = "db", env = "prod" }
    "web-rocky-01"  = { os = "rocky", ip = "172.18.0.2", ssh_port = 2202, role = "web", env = "prod" }
    "web-rocky-02"  = { os = "rocky", ip = "172.18.0.4", ssh_port = 2204, role = "web", env = "staging" }
  }
}

# Red con subred fija para poder asignar IPs estaticas.
resource "docker_network" "cluster" {
  name = "cluster_net"
  ipam_config {
    subnet  = "172.18.0.0/16"
    gateway = "172.18.0.1"
  }
}

# Una imagen por sistema operativo, construida desde los Dockerfile del repo (P1).
# El trigger reconstruye la imagen si cambia el Dockerfile o authorized_keys.
resource "docker_image" "img" {
  for_each = toset(distinct([for n in local.nodes : n.os]))
  name     = "grs-node-${each.value}:latest"
  build {
    context    = "${path.module}/../docker"
    dockerfile = "Dockerfile.${each.value}"
  }
  triggers = {
    dockerfile = filesha1("${path.module}/../docker/Dockerfile.${each.value}")
    keys       = filesha1("${path.module}/../docker/authorized_keys")
  }
}

resource "docker_container" "node" {
  for_each = local.nodes
  name     = each.key
  image    = docker_image.img[each.value.os].image_id
  must_run = true
  # Sin "command": se usa el CMD del Dockerfile (sshd -D).

  labels {
    label = "role"
    value = each.value.role
  }
  labels {
    label = "os"
    value = each.value.os
  }
  labels {
    label = "env"
    value = each.value.env
  }

  networks_advanced {
    name         = docker_network.cluster.name
    ipv4_address = each.value.ip
  }

  # SSH publicado en el host (127.0.0.1:220X). Necesario en macOS/Windows, donde
  # Docker corre en una VM y las IPs 172.18.0.x no son alcanzables desde el host.
  ports {
    internal = 22
    external = each.value.ssh_port
    ip       = "127.0.0.1"
  }
}

output "nodos" {
  description = "Nombre e IP de los nodos creados"
  value       = { for k, v in local.nodes : k => "${v.ip} (ssh: 127.0.0.1:${v.ssh_port})" }
}
