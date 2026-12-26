# nfs_host

Prepare phase installs missing NFS/CIFS tools, configures firewall ports, verifies local backing paths, runs the existing physical disk mount script on inventory-selected hosts, and ensures backing directories exist. Mount phase runs after the server play, waits for TCP/2049, and mounts the configured NFS share only on client VMs. It never force-unmounts a share or mounts the remote share over a configured NFS/Samba server's local export. Physical disks are not formatted. The existing external-drive script remains available separately via createmount.yml.
