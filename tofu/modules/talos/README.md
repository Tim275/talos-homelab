# talos

Talos cluster on Proxmox: downloads the image from the Image Factory once per host, creates the VMs, renders and applies the machine configs, bootstraps etcd and returns kubeconfig and talosconfig.

Providers are configured by the caller.
