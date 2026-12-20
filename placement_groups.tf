resource "hcloud_placement_group" "control_plane" {
  name = "${local.cluster_prefix}control-plane"
  type = "spread"
  labels = {
    "cluster" = var.cluster_name
  }
}

resource "hcloud_placement_group" "worker" {
  name = "${local.cluster_prefix}worker"
  type = "spread"
  labels = {
    "cluster" = var.cluster_name
  }
}

# Workers with a placement_group key go in "<cluster>-worker-<key>"; the rest
# stay in the default "worker" group above, so adding keys never moves an
# existing worker. Hetzner caps a spread group at 10 servers.
resource "hcloud_placement_group" "worker_extra" {
  for_each = toset([
    for node in var.worker_nodes : node.placement_group if node.placement_group != null
  ])
  name = "${local.cluster_prefix}worker-${each.key}"
  type = "spread"
  labels = {
    "cluster" = var.cluster_name
  }
}
