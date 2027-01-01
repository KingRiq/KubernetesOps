# NFS host client mounts

All active `ClusterGroup` nodes (control planes, workers and NFS server hosts themselves) mount all remote NFSv4.1 exports, skipping the export served by the current node, independently of which tool deploys the NFS server workloads.

| Server | NFS source | Client path | Local owner (skip) |
|---|---|---|---|
| Lunap | 192.168.0.236:/ | /mnt/windows/Lunap | l1 (`storage_node`) |
| Diana | 192.168.0.237:/ | /mnt/windows/Diana | d1 |
| Helios | 192.168.0.238:/ | /mnt/windows/Helios | h1 |

All other nodes mount all three exports. Owners continue using their physical local storage under `/mnt/windows/share`. Their own exports are excluded from every wait, preflight, mount and verification step. Existing self-mounts and fstab entries are left untouched; the role does not automatically unmount or remove them.

Physical server exports stay under `/mnt/windows/share`; do not mount clients there. Existing client directories must already exist, be real directories (not symlinks), and be empty when not mounted. No mountpoint directories or data files are created or removed by the role; it refuses conflicting mounts or fstab entries. The role waits for each required remote endpoint from every node and checks the source after mounting. It never force-unmounts a filesystem.

Run from ansible-rke2 after NFS servers and MetalLB are ready:

```bash
ansible-playbook -i inventory/Galaxia.yml mount_nfs.yml -e state=present
```

The main deployment calls this play after the application bootstrap. The standalone manual deploy_storage.yml also mounts clients after the server roles, unless nfs_mount_after_deploy=false is supplied. The separate play can be used with Argo CD without deploying or modifying Kubernetes NFS resources. For an unreachable endpoint or missing mount directory, the play fails instead of silently mounting fewer than all required remote servers. A completed previous mount can remain if another mount subsequently fails; rerun after resolving the cause.

Persistent mounts use _netdev,nofail and a systemd mount timeout so a reboot does not require a Kubernetes-hosted NFS service to be available before the node can boot. If servers were unavailable at boot, rerun the play after the cluster is healthy. No automatic unmount or data deletion is added. Kubernetes PV/PVC mounts remain independent.

Certificate backup data on Lunap is visible to remote clients at /mnt/windows/Lunap/Chaos_Cauldron/certs after client mounts succeed; l1 uses its existing local path under /mnt/windows/share/Lunap. Initial certificate recovery cannot depend on these client mounts if the NFS servers are themselves deployed by Argo CD.
