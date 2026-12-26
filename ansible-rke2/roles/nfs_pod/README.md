# NFS host preparation

The NFS servers and Samba are already deployed by the Argo CD Application
`nfs` in KingRiq/CoreApplications (applications/NFS_Server). This role
prepares Linux hosts only; it does not apply or delete Kubernetes workloads,
Services, PVs, PVCs, or ConfigMaps. It runs before Argo CD bootstrap without
depending on a running NFS service.

The role installs missing NFS/CIFS client packages, opens NFSv4/SMB TCP ports
and prepares local backing paths configured in the inventory. It refuses
to prepare storage paths backed by a network filesystem. It does not
force-unmount existing shares, modify ownership/permissions of existing
directories, or mount external disks. The separate createmount playbook
continues to manage the external disks on l1.

Galaxia has three NFS storage hosts (l1, d1, h1). The storage group remains
unchanged because the external-drive mount script is specific to l1.

Run from ansible-rke2:

    ansible-playbook -i inventory/Galaxia.yml deploy_storage.yml -e state=present

Host-level NFS mounting is optional and disabled by default. Kubernetes NFS
PVs do not need a host-level share mount. If desired, run the role again
after the Argo CD NFS application is healthy:

    ansible-playbook -i inventory/Galaxia.yml deploy_storage.yml -e state=present -e nfs_mount_host_share=true

This mounts the configured NFS service on client nodes only, never on
l1, d1 or h1. Existing unrelated mounts are not replaced. Existing host
mounts/fstab entries from the old role are not removed automatically.
If any storage host still has an old network mount at its backing path,
inspect it and migrate it manually before running host preparation.

The old NFS provisioner role is separate and is not changed by this PR.
