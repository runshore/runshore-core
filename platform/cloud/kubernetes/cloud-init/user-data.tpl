#cloud-config

hostname: ${hostname}
fqdn: ${hostname}.lab.local

users:
  - name: sybaseadmin
    sudo: ALL=(ALL) NOPASSWD:ALL
    groups: wheel
    shell: /bin/bash
    ssh_authorized_keys:
      - ${ssh_public_key}

package_update: true
package_upgrade: true

packages:
  - wget
  - curl
  - vim
  - tar
  - unzip
  - net-tools
  - chrony
  - lsof

write_files:
  - path: /etc/motd
    content: |
      ==========================================
      SYBASE PLATFORM ENGINEERING LAB
      ==========================================

runcmd:
  - systemctl enable chronyd
  - systemctl start chronyd
  - timedatectl set-timezone Europe/London
  - mkdir -p /sybase
  - mkdir -p /sybase/install
  - mkdir -p /sybase/data
  - mkdir -p /sybase/log
  - mkdir -p /sybase/backup
  - mkdir -p /sybase/archive
  - mkdir -p /sybase/tempdb
