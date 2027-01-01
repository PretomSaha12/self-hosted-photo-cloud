# Docker walks past UFW

Addresses here are examples.

## What the firewall said

```console
$ sudo ufw status
Default: deny (incoming), allow (outgoing)
22/tcp      ALLOW IN    192.168.1.0/24
2283/tcp    ALLOW IN    192.168.1.0/24
```

This reads as "only my own network can reach Immich".

## What was true

Immich's Compose file publishes the port with `2283:2283`, which means every address of the machine. Docker then writes its own rules:

```console
$ sudo iptables -t nat -S DOCKER
-A DOCKER ! -i br-xxxx -p tcp --dport 2283 -j DNAT --to-destination 172.18.0.2:2283
```

The rule rewrites the destination before UFW's chains are asked, and it has no condition on where the traffic comes from. So whoever can reach the machine can reach Immich, whatever UFW says.

## The repair

Live since January 2027.

Do not publish the port to the network:

```yaml
ports:
  - '127.0.0.1:2283:2283'
```

Tailscale Serve then offers it over HTTPS to devices on the private network, and to nobody else. [enable-tailscale.sh](../scripts/enable-tailscale.sh) makes this change, keeps a copy of the old file and checks that Immich still answers. The CI job in this repository tests the edit against Immich's current Compose file, so a change in its format shows up there first.

Afterwards Docker's rule has a destination, and nothing else listens:

```console
$ sudo iptables -t nat -S DOCKER
-A DOCKER -d 127.0.0.1/32 ! -i br-xxxx -p tcp --dport 2283 -j DNAT --to-destination 172.18.0.2:2283
$ ss -tln | grep 2283
LISTEN  127.0.0.1:2283
```

Tried from a laptop: the HTTPS address answers, and port 2283 is closed on the server's other addresses.

## What I took from it

A firewall's own status page is a statement of intent. To know what is open, look at what is listening and try it from another machine.
