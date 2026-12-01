mock_provider "proxmox" {
  mock_resource "proxmox_download_file" {
    defaults = {
      id = "local:import/talos.qcow2"
    }
  }
}
mock_provider "talos" {}
mock_provider "http" {
  mock_data "http" {
    defaults = {
      response_body = "{\"id\":\"abc123\"}"
    }
  }
}

variables {
  skip_cluster_health = true

  image = {
    version        = "v1.14.6"
    schematic_path = "image/schematic.yaml"
  }

  cluster = {
    name                          = "test"
    gateway                       = "192.0.2.1"
    proxmox_cluster               = "lab"
    kubernetes_version            = "v1.37.2"
    gateway_api_version           = "v1.7.0"
    kube_prometheus_stack_version = "93.6.1"
    cilium = {
      bootstrap_manifest_path = "inline-manifests/cilium-bootstrap.yaml"
      values_base_path        = "inline-manifests/coredns-config.yaml"
      values_overlay_path     = "inline-manifests/coredns-config.yaml"
    }
  }

  nodes = {
    ctrl-0   = { host_node = "a", machine_type = "controlplane", ip = "192.0.2.11", mac_address = "BC:24:11:00:00:01", vm_id = 101, cpu = 2, ram_dedicated = 4096 }
    worker-1 = { host_node = "a", machine_type = "worker", ip = "192.0.2.12", mac_address = "BC:24:11:00:00:02", vm_id = 102, cpu = 2, ram_dedicated = 4096, pool = "stateful" }
    worker-2 = { host_node = "b", machine_type = "worker", ip = "192.0.2.13", mac_address = "BC:24:11:00:00:03", vm_id = 103, cpu = 2, ram_dedicated = 4096, ceph_disk_size = 100 }
  }
}

run "one_image_per_host" {
  command = plan

  assert {
    condition     = toset(keys(proxmox_download_file.this)) == toset(["a_abc123_v1.14.6", "b_abc123_v1.14.6"])
    error_message = "each host downloads the image once"
  }
}

run "vm_layout" {
  command = plan

  assert {
    condition     = proxmox_virtual_environment_vm.this["worker-1"].tags == tolist(["k8s", "worker", "stateful"])
    error_message = "pool becomes a VM tag"
  }

  assert {
    condition     = length(proxmox_virtual_environment_vm.this["worker-2"].disk) == 2 && length(proxmox_virtual_environment_vm.this["worker-1"].disk) == 1
    error_message = "ceph disk only when ceph_disk_size > 0"
  }

  assert {
    condition     = local.kubernetes_endpoint == "192.0.2.11"
    error_message = "without VIP the first control plane is the endpoint"
  }
}

run "rejects_unknown_machine_type" {
  command = plan

  variables {
    nodes = {
      n = { host_node = "a", machine_type = "master", ip = "192.0.2.11", mac_address = "BC:24:11:00:00:01", vm_id = 101, cpu = 2, ram_dedicated = 4096 }
    }
  }

  expect_failures = [var.nodes]
}

run "requires_a_control_plane" {
  command = plan

  variables {
    nodes = {
      n = { host_node = "a", machine_type = "worker", ip = "192.0.2.11", mac_address = "BC:24:11:00:00:01", vm_id = 101, cpu = 2, ram_dedicated = 4096 }
    }
  }

  expect_failures = [var.nodes]
}
