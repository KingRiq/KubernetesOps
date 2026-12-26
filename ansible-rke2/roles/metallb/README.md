# MetalLB

The role uses the official Helm repository and selects the latest stable chart version. It runs
once per cluster and configures native Layer 2 mode. The chart manages its own
CRDs, controller, speaker, RBAC and webhook. There is no downloaded native
manifest to maintain. Standard chart values live in `files/values.yml` and may
be overridden through `metallb_values`. Address pools belong in the inventory.

## Install or upgrade

From `ansible-rke2`, with Helm installed and a healthy control plane:

    ansible-playbook -i inventory/Galaxia.yml deploy_metallb.yml --limit diana -e ansible_host=192.168.0.99

Run the playbook again to install or upgrade to the latest stable chart. The
repository index is refreshed on each run. New releases may contain breaking
changes, so review upstream release notes before upgrading. Leave `metallb_ip_range` empty or set
`metallb_manage_networking=false` if another system owns the networking CRs.

For a fresh deployment replacing the old manifest-based installation, first
back up its configuration and remove the old installation yourself during a
maintenance window. Do not run two MetalLB installations concurrently.
Removing MetalLB can interrupt every LoadBalancer endpoint, including NFS.
Record the existing allocations before removal; deleting its CRDs destroys
their custom resources. The role does not automatically uninstall or adopt
legacy installations.

The Galaxia inventory retains the wide address pool. Before configuring it,
check the actual node, DHCP and kube-vip addresses. The role rejects overlaps
with reserved inventory node addresses and the configured kube-vip. The current
inventory has kube-vip at 192.168.0.250, also requested by Pi-hole in
CoreApplications; resolve that conflict before applying the full role. The
original pool already excludes 192.168.1.250. No VIP or service is renumbered
by the role. The guard cannot check all external devices or DHCP leases.

## Future Argo CD management

Use the same repository, release name, namespace and Helm values
in an Argo CD Application, with the IPAddressPool and L2Advertisement as
separate Git-managed resources. Stop applying this Ansible role once Argo CD
takes ownership. Plan the handoff and verify Helm/Argo resource ownership rather
than uninstalling a Helm release from underneath Argo-managed resources.

## Verification

    helm -n metallb-system status metallb
    kubectl -n metallb-system get deploy,ds,pods
    kubectl get svc -A -o wide
    kubectl top pods -n kube-system | grep -E 'kube-apiserver|etcd-'

Check that ServiceL2Status API create/delete traffic has returned to normal.
