# A separate state: the add-on needs a schedulable pool, which doesn't exist
# during the aws/eks apply (ADR 0001, D2). EKS installs the snapshot CRDs.
variable "cluster_name" {
  description = "Name of the EKS cluster with the Auto Mode pools installed."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^[A-Za-z0-9][A-Za-z0-9_-]{0,99}$", var.cluster_name))
    error_message = "cluster_name must be a valid EKS cluster name."
  }
}

resource "aws_eks_addon" "snapshot_controller" {
  cluster_name = var.cluster_name
  addon_name   = "snapshot-controller"
}
