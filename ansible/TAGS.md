# Convencion de tags (Ansible)

Cada tarea lleva UN tag segun su fase. Asi se puede lanzar solo una parte.

| Tag | Que hace | Ejemplo |
|---|---|---|
| `install` | instalar paquetes | procps, nginx |
| `config` | escribir ficheros de configuracion | nodo.conf, nginx.conf |
| `service` | arrancar/reiniciar procesos | sshd, nginx |
| `security` | hardening y politicas | sshd_config, sudo, firewall |
| `verify` | comprobaciones, no cambian nada | puerto abierto, fichero existe |

Reglas: tag `security` para todo lo de la Persona 4; `verify` nunca modifica el nodo.
En un rol, poner `tags: [x]` en cada tarea (o `tags: [x]` al llamar al rol en el playbook).

## Comandos

```bash
cd ansible
ansible-playbook site.yml -i inventory/hosts_mac.yml --list-tags   # ver tags
ansible-playbook site.yml -i inventory/hosts_mac.yml --list-tasks  # ver tareas y sus tags
ansible-playbook site.yml -i inventory/hosts_mac.yml --tags config # solo configuracion
ansible-playbook site.yml -i inventory/hosts_mac.yml --tags "install,config"
ansible-playbook site.yml -i inventory/hosts_mac.yml --skip-tags security
ansible-playbook site.yml -i inventory/hosts_mac.yml --tags verify # solo comprobar
ansible-playbook site.yml -i inventory/hosts_mac.yml -e lote=2     # oleadas de 2 nodos
ansible-playbook site.yml -i inventory/hosts_mac.yml --limit webservers   # solo un grupo
```
(En Linux, quitar `-i inventory/hosts_mac.yml`.)

## Casos de uso de despliegue parcial
- Cambio de configuracion en 1000 nodos: `--tags config` (no reinstala ni toca seguridad).
- Parche de seguridad urgente: `--tags security`.
- Comprobar el estado sin tocar nada: `--tags verify`.
- Actualizar sin parar todo el servicio: `-e lote=50` (oleadas de 50; si falla >30 % del lote, se detiene).
