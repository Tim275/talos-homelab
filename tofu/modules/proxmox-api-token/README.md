# proxmox-api-token

Service user with a privilege-separated API token. User and token get the same role on `/`, because a privsep token only has what both ACLs allow.
