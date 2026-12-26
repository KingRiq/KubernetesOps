# Independent storage layout

Match CoreApplications PR #23: the local parent /mnt/windows/share is an ordinary directory. Each NFS server exports only its own local root:

- l1: /mnt/windows/share/Lunap (including the physical Chaos_Cauldron and Apple mounts)
- d1: /mnt/windows/share/Diana
- h1: /mnt/windows/share/Helios

Crystal_Tokyo remains a separate Windows mount directly beneath share. No VM cross-mounts, combined host filesystem, or automated NFS client fstab entries. File Browser can present independent NFS volumes together at application level. Other Kubernetes applications can continue using their individual NFS PVs. Samba remains on the Lunap storage node and serves its local share; it is not an aggregator of the other servers.

The role checks only the owning nodes' local export paths and Lunap's physical mounts. It does not create, rename, delete, move or change permissions of data directories. It does not mount/unmount remote NFS filesystems or edit client fstab entries.

## Existing cluster

1. CoreApplications #23 has already merged. Before applying the role or syncing storage changes, suspend Argo CD auto-sync/self-heal for storage and dependent apps. Stop affected NFS consumers, backup jobs and Samba before stopping NFS servers.
2. Inspect existing host mounts and fstab. If old host NFS cross-mounts or root-share mounts exist, identify their sources and remove only those verified mounts and corresponding fstab entries manually during maintenance. Do not force/lazy unmount or remove directories. Leave separate Windows mounts alone. The playbook will not clean up existing mounts.
3. On l1, if necessary, unmount APPLE before CC and remount using createmount.sh at operator-prepared targets. The script checks labels, UUIDs and empty mountpoints. Keep unrelated local data in place; do not copy or move files.
4. Verify Diana and Helios roots expose actual existing data, not empty replacement directories. Existing PVs, Longhorn backup URLs and other clients may reference /Diana, /Galaxia or /Chaos_Cauldron relative to the old export roots. Diana and Helios StorageClasses still generate /Chaos_Cauldron/Galactic_Kingdom paths. Existing external-host claims may refer to Crystal_Tokyo outside Lunap's new export. Audit these clients before starting provisioners or dependent workloads. Do not delete or recreate claims automatically.
5. Apply corrected manifests only after backing storage is verified. Verify each NFS export independently and mount the required volumes directly in File Browser. No File Browser configuration changes are included here. Resume dependent workloads and Argo CD only after verification.

No StorageClass, PV or PVC definitions are changed here. The export path changes are not necessarily backward compatible. No live runtime test has been performed.
