# Adding Services to Your Firewall

This guide explains how to expose Docker container services through your firewall with proper security controls.

## Overview

The base configuration blocks **all Docker ports** by default. To expose a service, you need to add explicit whitelist rules in `/etc/firewalld/direct.xml`.

Each service requires **4 rules** for complete protection:

1. **Set rate limit counter** - Track connection attempts
2. **Log violations** - Record abuse attempts
3. **Drop violations** - Block abusers
4. **Allow legitimate traffic** - Forward to Docker

## Basic Service Template

Replace the placeholders with your values:

- `YOUR_NETWORK/MASK` - Your local network (e.g., `192.168.1.0/24`)
- `PORT` - Service port number (e.g., `8123`)
- `SERVICE_NAME` - Short identifier (e.g., `HA` for Home Assistant)
- `RATE_LIMIT` - Max connections per minute (e.g., `20`)
- `PRIORITY` - Rule priority (use 100, 104, 108, etc. - increment by 4)

```xml
<!-- SERVICE_NAME on port PORT -->
<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="PRIORITY">
  -s YOUR_NETWORK/MASK -p tcp -m tcp --dport PORT 
  -m state --state NEW -m recent --set --name SERVICE_NAME_LIMIT
</rule>

<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="PRIORITY+1">
  -s YOUR_NETWORK/MASK -p tcp -m tcp --dport PORT 
  -m state --state NEW -m recent --update --seconds 60 --hitcount RATE_LIMIT --name SERVICE_NAME_LIMIT 
  -j LOG --log-prefix "SERVICE_NAME_RATE_LIMIT: "
</rule>

<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="PRIORITY+2">
  -s YOUR_NETWORK/MASK -p tcp -m tcp --dport PORT 
  -m state --state NEW -m recent --update --seconds 60 --hitcount RATE_LIMIT --name SERVICE_NAME_LIMIT 
  -j DROP
</rule>

<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="PRIORITY+3">
  -s YOUR_NETWORK/MASK -p tcp -m tcp --dport PORT -j DOCKER
</rule>
```

## Step-by-Step Example: Home Assistant

Let's expose Home Assistant (port 8123) from local network 192.168.1.0/24:

### 1. Open the configuration file

```bash
sudo nano /etc/firewalld/direct.xml
```

### 2. Find the insertion point

Look for this comment (around line 67):

```xml
  <!-- Log and block unauthorized external access attempts -->
```

**Add your rules BEFORE this line.**

### 3. Add the Home Assistant rules

```xml
<!-- Home Assistant on port 8123 -->
<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="100">
  -s 192.168.1.0/24 -p tcp -m tcp --dport 8123 
  -m state --state NEW -m recent --set --name HA_LIMIT
</rule>

<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="101">
  -s 192.168.1.0/24 -p tcp -m tcp --dport 8123 
  -m state --state NEW -m recent --update --seconds 60 --hitcount 20 --name HA_LIMIT 
  -j LOG --log-prefix "HA_RATE_LIMIT: "
</rule>

<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="102">
  -s 192.168.1.0/24 -p tcp -m tcp --dport 8123 
  -m state --state NEW -m recent --update --seconds 60 --hitcount 20 --name HA_LIMIT 
  -j DROP
</rule>

<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="103">
  -s 192.168.1.0/24 -p tcp -m tcp --dport 8123 -j DOCKER
</rule>
```

### 4. Reload firewalld

```bash
sudo firewall-cmd --reload
```

### 5. Verify

From your local network:

```bash
curl http://YOUR_SERVER:8123
```

Should work. From outside your network, it should be blocked.

### 6. Monitor logs

```bash
sudo journalctl -f | grep HA_
```

You'll see rate limit violations and legitimate traffic.

## Multiple Services Example

Adding PostgreSQL (5432) and MQTT (1883):

```xml
<!-- Home Assistant on port 8123 -->
<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="100">
  -s 192.168.1.0/24 -p tcp -m tcp --dport 8123 
  -m state --state NEW -m recent --set --name HA_LIMIT
</rule>
<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="101">
  -s 192.168.1.0/24 -p tcp -m tcp --dport 8123 
  -m state --state NEW -m recent --update --seconds 60 --hitcount 20 --name HA_LIMIT 
  -j LOG --log-prefix "HA_RATE_LIMIT: "
</rule>
<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="102">
  -s 192.168.1.0/24 -p tcp -m tcp --dport 8123 
  -m state --state NEW -m recent --update --seconds 60 --hitcount 20 --name HA_LIMIT 
  -j DROP
</rule>
<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="103">
  -s 192.168.1.0/24 -p tcp -m tcp --dport 8123 -j DOCKER
</rule>

<!-- PostgreSQL on port 5432 -->
<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="104">
  -s 192.168.1.0/24 -p tcp -m tcp --dport 5432 
  -m state --state NEW -m recent --set --name PSQL_LIMIT
</rule>
<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="105">
  -s 192.168.1.0/24 -p tcp -m tcp --dport 5432 
  -m state --state NEW -m recent --update --seconds 60 --hitcount 50 --name PSQL_LIMIT 
  -j LOG --log-prefix "PSQL_RATE_LIMIT: "
</rule>
<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="106">
  -s 192.168.1.0/24 -p tcp -m tcp --dport 5432 
  -m state --state NEW -m recent --update --seconds 60 --hitcount 50 --name PSQL_LIMIT 
  -j DROP
</rule>
<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="107">
  -s 192.168.1.0/24 -p tcp -m tcp --dport 5432 -j DOCKER
</rule>

<!-- MQTT on port 1883 -->
<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="108">
  -s 192.168.1.0/24 -p tcp -m tcp --dport 1883 
  -m state --state NEW -m recent --set --name MQTT_LIMIT
</rule>
<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="109">
  -s 192.168.1.0/24 -p tcp -m tcp --dport 1883 
  -m state --state NEW -m recent --update --seconds 60 --hitcount 100 --name MQTT_LIMIT 
  -j LOG --log-prefix "MQTT_RATE_LIMIT: "
</rule>
<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="110">
  -s 192.168.1.0/24 -p tcp -m tcp --dport 1883 
  -m state --state NEW -m recent --update --seconds 60 --hitcount 100 --name MQTT_LIMIT 
  -j DROP
</rule>
<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="111">
  -s 192.168.1.0/24 -p tcp -m tcp --dport 1883 -j DOCKER
</rule>
```

## Rate Limit Recommendations

| Service Type | Recommended Limit | Reason |
|--------------|-------------------|--------|
| Web UI (HA, Admin) | 20/min | Human interaction, page loads |
| Database (PostgreSQL, MySQL) | 50/min | Backend connections, queries |
| Message Broker (MQTT, RabbitMQ) | 100/min | High-frequency IoT messages |
| API endpoints | 30/min | API calls, automations |
| SSH, Remote Desktop | 3/min | Manual access only |

Adjust based on your usage patterns. Monitor logs to fine-tune.

## Advanced: Different Source Networks

Allow service from multiple networks:

```xml
<!-- Home Assistant: Local network -->
<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="100">
  -s 192.168.1.0/24 -p tcp -m tcp --dport 8123 
  -m state --state NEW -m recent --set --name HA_LOCAL_LIMIT
</rule>
<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="101">
  -s 192.168.1.0/24 -p tcp -m tcp --dport 8123 
  -m state --state NEW -m recent --update --seconds 60 --hitcount 20 --name HA_LOCAL_LIMIT 
  -j LOG --log-prefix "HA_LOCAL_RATE_LIMIT: "
</rule>
<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="102">
  -s 192.168.1.0/24 -p tcp -m tcp --dport 8123 
  -m state --state NEW -m recent --update --seconds 60 --hitcount 20 --name HA_LOCAL_LIMIT 
  -j DROP
</rule>
<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="103">
  -s 192.168.1.0/24 -p tcp -m tcp --dport 8123 -j DOCKER
</rule>

<!-- Home Assistant: VPN network -->
<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="104">
  -s 10.8.0.0/24 -p tcp -m tcp --dport 8123 
  -m state --state NEW -m recent --set --name HA_VPN_LIMIT
</rule>
<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="105">
  -s 10.8.0.0/24 -p tcp -m tcp --dport 8123 
  -m state --state NEW -m recent --update --seconds 60 --hitcount 10 --name HA_VPN_LIMIT 
  -j LOG --log-prefix "HA_VPN_RATE_LIMIT: "
</rule>
<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="106">
  -s 10.8.0.0/24 -p tcp -m tcp --dport 8123 
  -m state --state NEW -m recent --update --seconds 60 --hitcount 10 --name HA_VPN_LIMIT 
  -j DROP
</rule>
<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="107">
  -s 10.8.0.0/24 -p tcp -m tcp --dport 8123 -j DOCKER
</rule>
```

## Advanced: UDP Services

For UDP services (e.g., DNS, VPN):

```xml
<!-- DNS on port 53 UDP -->
<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="200">
  -s 192.168.1.0/24 -p udp -m udp --dport 53 
  -m state --state NEW -m recent --set --name DNS_LIMIT
</rule>
<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="201">
  -s 192.168.1.0/24 -p udp -m udp --dport 53 
  -m state --state NEW -m recent --update --seconds 60 --hitcount 200 --name DNS_LIMIT 
  -j LOG --log-prefix "DNS_RATE_LIMIT: "
</rule>
<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="202">
  -s 192.168.1.0/24 -p udp -m udp --dport 53 
  -m state --state NEW -m recent --update --seconds 60 --hitcount 200 --name DNS_LIMIT 
  -j DROP
</rule>
<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="203">
  -s 192.168.1.0/24 -p udp -m udp --dport 53 -j DOCKER
</rule>
```

## Troubleshooting

### Service not accessible

1. Check firewalld is running: `sudo firewall-cmd --state`
2. Verify rules loaded: `sudo iptables -t nat -L DOCKER-BLOCK -n -v`
3. Check source IP matches: `ip addr show`
4. Test from correct network

### Too many rate limit blocks

Increase `--hitcount` value in rules 2 and 3.

### Service accessible from internet

1. Verify no other firewall rules (check cloud provider firewall)
2. Confirm source restriction: `sudo iptables -t nat -L DOCKER-BLOCK -n -v`
3. Check logs: `sudo journalctl | grep DOCKER_EXTERNAL_BLOCKED`

## Best Practices

1. **Start restrictive** - Allow only your local network initially
2. **Monitor logs** - Watch for legitimate vs. malicious traffic
3. **Test changes** - Use `--timeout` flag for testing: `sudo firewall-cmd --timeout=300 --reload`
4. **Document services** - Comment each service in `direct.xml`
5. **Regular reviews** - Audit rules quarterly
6. **Backup first** - Copy `direct.xml` before changes

## Automation

For large deployments, consider:

- **Firewall Manager UI** - Visual management: [github.com/jordanauge/homeassistant-firewall-manager](https://github.com/jordanauge/homeassistant-firewall-manager)
- **Ansible** - Configuration as code
- **Git** - Version control your firewall rules

## See Also

- [Security Model](SECURITY.md) - Understanding the architecture
- [Zone Configuration](ZONES.md) - Managing firewalld zones
- [Troubleshooting](TROUBLESHOOTING.md) - Common issues
- [Advanced Features](ADVANCED.md) - IPv6, logging, performance
