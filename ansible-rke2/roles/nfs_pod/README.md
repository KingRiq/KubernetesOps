# nfs_pod

Deploys the NFSv4 server pods and Samba directly through Kubernetes, independently of Argo CD. Server names, placement, backing paths, IPs, optional external claims, and Samba mounts are configured in inventory. The current Galaxia endpoints and export aliases match CoreApplications. Recreate avoids overlapping server pods on one host. The server role waits for all workloads to roll out; client mounts run in the final play. External PVCs may remain Pending until their provisioner is installed; neither server depends on those claims. Existing legacy unused Samba PV/PVC and axion claims are not deleted or recreated.

Run from ansible-rke2:

    ansible-playbook -i inventory/Galaxia.yml deploy_storage.yml -e state=present

The full rke2.yml invokes the same three-stage playbook before installing Argo CD. Do not have Argo CD and Ansible simultaneously reconcile divergent versions of these resources; the names are intentionally aligned for later handoff. No new Helm chart or downloaded manifest is required. Existing storage data and mounts are not deleted. The role retains current export options (including async and no_root_squash) and container images; these are configurable. Verify external disk mounts and existing data before deploying. For fresh standalone clusters, install the NFS provisioner separately if dynamic PVCs are needed.

The two roles are nfs_host (prepare and mount) and nfs_pod (Kubernetes deployments).
