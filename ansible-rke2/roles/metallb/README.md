# MetalLB

The native manifest in `files/metallb-native.yaml` is the unmodified upstream
[v0.16.2 native release](https://github.com/metallb/metallb/blob/v0.16.2/config/manifests/metallb-native.yaml).
This release includes the ServiceL2Status / ServiceBGPStatus reconciliation fix
in [#3079](https://github.com/metallb/metallb/pull/3079).
Use tagged release manifests, not the upstream development branch.

## Upgrade the existing installation

From the `ansible-rke2` directory, run against one healthy control plane with
a reachable Ansible management address:

```sh
ansible-playbook -i inventory/Galaxia.yml deploy_metallb.yml --limit diana -e ansible_host=192.168.0.99 -e metallb_manage_networking=false
```

This performs an in-place native upgrade, waits for controller and speaker
rollouts and ready webhook endpoints, and does not rewrite the live pool or
L2Advertisement. Allow for brief LoadBalancer connectivity interruptions.
Do not uninstall MetalLB or delete its CRDs, memberlist Secret or namespace.

The full role defaults to managing the existing wide pool and validates
configured and live node IPs plus configured/live kube-vip addresses before
applying it. Galaxia's current main inventory sets kube-vip to 192.168.0.250,
which also appears as Pi-hole's static LoadBalancer address in CoreApplications.
The original wide pool already excludes 192.168.1.250. Verify the live VIP
and resolve that reservation conflict separately before using network-management
mode; the software-only upgrade does not change the VIP or address allocations.
Keep DHCP and any other non-Kubernetes static IPs outside the pool as well.

After the upgrade, verify the controller and speaker versions, the allocated
LoadBalancer addresses, and repeat the 15-second API request-counter comparison
for servicel2statuses. A stable release reduces risk, but live verification is
needed to confirm the reconciliation storm is resolved.
