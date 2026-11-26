variable "ssh_cidr"   { type = string }
variable "ssh_user"   { type = string }
variable "ssh_pubkey" { type = string }
variable "spot" {
  type    = bool
  default = false
}
locals { name = "dbplat-demo" }

terraform {
  required_providers {
    google = { source = "hashicorp/google", version = ">= 5.0" }
  }
}
variable "project"      { type = string }
variable "zone"         { type = string }
variable "machine_type" { type = string }

provider "google" {
  project = var.project
  zone    = var.zone
}

resource "google_compute_firewall" "ssh" {
  name          = "${local.name}-ssh"
  network       = "default"
  direction     = "INGRESS"
  source_ranges = [var.ssh_cidr]
  target_tags   = [local.name]
  allow {
    protocol = "tcp"
    ports    = ["22"]
  }
}

resource "google_compute_instance" "demo" {
  name         = local.name
  machine_type = var.machine_type
  tags         = [local.name]
  labels       = { purpose = local.name }

  boot_disk {
    auto_delete = true
    initialize_params {
      image = "ubuntu-os-cloud/ubuntu-2404-lts-amd64"
      size  = 200
      type  = "pd-balanced"
    }
  }
  network_interface {
    network = "default"
    access_config {}
  }
  metadata = {
    enable-oslogin = "FALSE"
    ssh-keys       = "${var.ssh_user}:${var.ssh_pubkey}"
  }
  scheduling {
    provisioning_model          = var.spot ? "SPOT" : "STANDARD"
    preemptible                 = var.spot
    automatic_restart           = !var.spot
    instance_termination_action = var.spot ? "STOP" : null
  }
  lifecycle {
    ignore_changes = [boot_disk[0].initialize_params[0].image]
  }
}
