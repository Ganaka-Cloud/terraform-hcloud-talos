mock_provider "hcloud" {
  mock_data "hcloud_location" {
    defaults = {
      name         = "nbg1"
      network_zone = "eu-central"
    }
  }
  mock_data "hcloud_image" {
    defaults = {
      id = 100
    }
  }
  mock_resource "hcloud_network" {
    defaults = {
      id = "10"
    }
  }
  mock_resource "hcloud_primary_ip" {
    defaults = {
      id = "20"
    }
  }
  mock_resource "hcloud_ssh_key" {
    defaults = {
      id = "30"
    }
  }
  mock_resource "hcloud_firewall" {
    defaults = {
      id = "40"
    }
  }
}

mock_provider "talos" {
  mock_resource "talos_cluster_kubeconfig" {
    defaults = {
      kubernetes_client_configuration = {
        host               = "https://192.0.2.10:6443"
        ca_certificate     = "dGVzdA=="
        client_certificate = "dGVzdA=="
        client_key         = "dGVzdA=="
      }
    }
  }
}
mock_provider "helm" {}
mock_provider "kubectl" {}
mock_provider "tls" {}
mock_provider "http" {
  mock_data "http" {
    defaults = {
      response_body = "192.0.2.1"
      status_code   = 200
    }
  }
}

# Distinct ids per group, so each assertion shows which group a server joined.
override_resource {
  target = hcloud_placement_group.control_plane
  values = { id = "1" }
}

override_resource {
  target = hcloud_placement_group.worker
  values = { id = "2" }
}

variables {
  hcloud_token       = "test-token"
  cluster_name       = "test"
  cluster_prefix     = true
  location_name      = "nbg1"
  talos_version      = "v1.14.8"
  kubernetes_version = "1.36.8"
  control_plane_nodes = [
    { id = 1, type = "cx33" },
  ]
}

run "workers_without_keys_stay_in_the_default_group" {
  command = apply

  variables {
    worker_nodes = [for i in range(1, 11) : { id = i, type = "cx33" }]
  }

  assert {
    condition     = length(hcloud_placement_group.worker_extra) == 0
    error_message = "Workers without a placement_group key must not create extra groups."
  }

  assert {
    condition     = hcloud_placement_group.worker.name == "test-worker"
    error_message = "The default worker group keeps its name."
  }

  assert {
    condition     = alltrue([for s in hcloud_server.workers : s.placement_group_id == 2])
    error_message = "Every worker without a key joins the default worker group."
  }
}

run "keyed_workers_get_their_own_group" {
  command = apply

  variables {
    worker_nodes = concat(
      [for i in range(1, 7) : { id = i, type = "cx33" }],
      [for i in range(7, 13) : { id = i, type = "cx33", placement_group = "2" }],
    )
  }

  override_resource {
    target = hcloud_placement_group.worker_extra
    values = { id = "3" }
  }

  assert {
    condition     = keys(hcloud_placement_group.worker_extra) == ["2"]
    error_message = "One extra group per distinct key."
  }

  assert {
    condition     = hcloud_placement_group.worker_extra["2"].name == "test-worker-2" && hcloud_placement_group.worker_extra["2"].type == "spread"
    error_message = "An extra group is a spread group named <cluster>-worker-<key>."
  }

  assert {
    condition     = alltrue([for i in range(1, 7) : hcloud_server.workers["test-worker-${i}"].placement_group_id == 2])
    error_message = "Workers 1-6 have no key and stay in the default group."
  }

  assert {
    condition     = alltrue([for i in range(7, 13) : hcloud_server.workers["test-worker-${i}"].placement_group_id == 3])
    error_message = "Workers 7-12 join the group for key 2."
  }

  assert {
    condition     = hcloud_server.control_planes["test-control-plane-1"].placement_group_id == 1
    error_message = "Control planes stay in their own group."
  }
}

run "eleven_workers_in_one_group_are_refused" {
  command = plan

  variables {
    worker_nodes = [for i in range(1, 12) : { id = i, type = "cx33" }]
  }

  expect_failures = [var.worker_nodes]
}

run "eleven_workers_under_one_key_are_refused" {
  command = plan

  variables {
    worker_nodes = concat(
      [{ id = 1, type = "cx33" }],
      [for i in range(2, 13) : { id = i, type = "cx33", placement_group = "b" }],
    )
  }

  expect_failures = [var.worker_nodes]
}

run "keys_must_be_lowercase_names" {
  command = plan

  variables {
    worker_nodes = [{ id = 1, type = "cx33", placement_group = "Group_B" }]
  }

  expect_failures = [var.worker_nodes]
}

run "contiguous_ids_keep_the_addresses_of_1_to_n" {
  command = apply

  variables {
    worker_nodes = [for i in range(1, 4) : { id = i, type = "cx33" }]
  }

  assert {
    condition     = endswith(one(hcloud_server.workers["test-worker-1"].network).ip, ".201") && endswith(one(hcloud_server.workers["test-worker-3"].network).ip, ".203")
    error_message = "Worker <id> keeps private IP .200 + id, as the id-th of 1..N had."
  }

  assert {
    condition     = toset(keys(hcloud_primary_ip.worker_ipv4)) == toset(["1", "2", "3"]) && hcloud_primary_ip.worker_ipv4["2"].name == "test-worker-2-ipv4"
    error_message = "Worker primary IPs are keyed by worker id and keep their names."
  }
}

run "removing_a_middle_worker_leaves_the_others" {
  command = apply

  variables {
    worker_nodes = [{ id = 1, type = "cx33" }, { id = 3, type = "cx33" }]
  }

  assert {
    condition     = toset(keys(hcloud_server.workers)) == toset(["test-worker-1", "test-worker-3"])
    error_message = "Removing worker 2 keeps worker 3's name."
  }

  assert {
    condition     = endswith(one(hcloud_server.workers["test-worker-3"].network).ip, ".203")
    error_message = "Removing worker 2 keeps worker 3's private IP."
  }

  assert {
    condition     = toset(keys(hcloud_primary_ip.worker_ipv4)) == toset(["1", "3"])
    error_message = "Removing worker 2 removes only its primary IP."
  }
}

run "sparse_ids_across_two_groups" {
  command = apply

  variables {
    worker_nodes = concat(
      [for i in range(13, 17) : { id = i, type = "cx43" }],
      [for i in range(17, 21) : { id = i, type = "cx43", placement_group = "2" }],
    )
  }

  override_resource {
    target = hcloud_placement_group.worker_extra
    values = { id = "3" }
  }

  assert {
    condition     = toset(keys(hcloud_server.workers)) == toset([for i in range(13, 21) : "test-worker-${i}"])
    error_message = "Workers are named by id, gaps and all."
  }

  assert {
    condition     = endswith(one(hcloud_server.workers["test-worker-13"].network).ip, ".213") && endswith(one(hcloud_server.workers["test-worker-20"].network).ip, ".220")
    error_message = "A sparse id gets private IP .200 + id."
  }

  assert {
    condition     = alltrue([for i in range(13, 17) : hcloud_server.workers["test-worker-${i}"].placement_group_id == 2]) && alltrue([for i in range(17, 21) : hcloud_server.workers["test-worker-${i}"].placement_group_id == 3])
    error_message = "Sparse ids keep their placement groups."
  }

  assert {
    condition     = hcloud_server.workers["test-worker-13"].server_type == "cx43"
    error_message = "A worker keeps its type."
  }
}

run "duplicate_worker_ids_are_refused" {
  command = plan

  variables {
    worker_nodes = [{ id = 2, type = "cx33" }, { id = 2, type = "cx33" }]
  }

  expect_failures = [var.worker_nodes]
}

run "worker_id_zero_is_refused" {
  command = plan

  variables {
    worker_nodes = [{ id = 0, type = "cx33" }]
  }

  expect_failures = [var.worker_nodes]
}

run "worker_id_over_99_is_refused" {
  command = plan

  variables {
    worker_nodes = [{ id = 100, type = "cx33" }]
  }

  expect_failures = [var.worker_nodes]
}
