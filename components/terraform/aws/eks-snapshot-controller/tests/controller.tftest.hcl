mock_provider "aws" {}

run "managed_controller" {
  command = plan
  variables {
    cluster_name = "acme-ci"
  }
  assert {
    condition     = aws_eks_addon.snapshot_controller.cluster_name == "acme-ci" && aws_eks_addon.snapshot_controller.addon_name == "snapshot-controller"
    error_message = "install the snapshot controller on the supplied cluster"
  }
}

run "invalid_cluster" {
  command = plan
  variables {
    cluster_name = " "
  }
  expect_failures = [var.cluster_name]
}
