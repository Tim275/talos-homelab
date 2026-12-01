mock_provider "kubernetes" {}

variables {
  rgw_address = "192.0.2.10"
  values      = null
}

run "ci_without_values" {
  command = plan

  assert {
    condition     = kubernetes_secret_v1.mon.data.fsid == ""
    error_message = "without values the secrets stay empty"
  }

  assert {
    condition     = toset(keys(kubernetes_secret_v1.csi)) == toset(["node", "provisioner"])
    error_message = "one CSI secret per role"
  }

  assert {
    condition     = toset(one(kubernetes_endpoint_slice_v1.rgw.endpoint).addresses) == toset(["192.0.2.10"])
    error_message = "RGW endpoint must use rgw_address"
  }
}

run "rejects_hostname" {
  command = plan

  variables {
    rgw_address = "rgw.example.org"
  }

  expect_failures = [var.rgw_address]
}
