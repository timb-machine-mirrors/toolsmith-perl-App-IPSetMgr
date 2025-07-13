# ipsetmgr - a tool for management and deployment of ipset data

## Lots needs to be documented, but let's get some basics down.


### System structure

**ipsetmgr** is based around maintaining sets of IP data to be used for access/blocking
via the ipset command. **ipsetmgr** makes no distinction between IPV4 and IPV6; it is
only within the consumer modules where any differentiation requirements are handled.


### General command structure

```
    ipsetmgr --command something --setname nameofset --filename /var/tmp/somestuff
```


### Examples

Initialise the database.

```
ipsetmgr --command init
```

Create a set or two

```
ipsetmgr --command addset --setname friends
ipsetmgr --command addset --setname enemies
```

Load an existing list of IPs into a set

```
ipsetmgr --command bulkload --setname friends --filename friends_ips
ipsetmgr --command bulkload --setname enemies --filename enemies_ips
```

Assign a consumer of a set as IPSets

```
ipsetmgr --command consumer --setname friends --consumer IPSets
ipsetmgr --command consumer --setname enemies --consumer IPSets
```

Apply the set data to the assigned consumers

```
ipsetmgr --command apply --setname friends --timings
ipsetmgr --command apply --setname enemies --timings
```

Additionally there is an --apply option which can be used along with another command (assuming a consumer is already defined, or being defined).

```
ipsetmgr --command bulkload --setname friends --filename friends_ips --apply
ipsetmgr --command consumer --setname friends --consumer IPSets --apply
```

And since there is no conflict in parameter use for the previous ideas we can wrap everything up in one go

```
ipsetmgr --command addset --setname friends --consumer IPSets --filename friends_ips --apply --timings
ipsetmgr --command addset --setname enemies --consumer IPSets --filename enemies_ips --apply --timings
```

Not into using IPSets ? No problem, try nftables.

```
ipsetmgr --command addset --setname friends --consumer NFTables --filename friends_ips --apply --timings
ipsetmgr --command addset --setname enemies --consumer NFTables --filename enemies_ips --apply --timings
```

Land of plenty, multiple consumers

```
ipsetmgr --command consumer --setname friends --consumer NFTables --apply
```


Load ASN data  (repeat when needed)

```
curl -O https://iptoasn.com/data/ip2asn-combined.tsv.gz
ipsetmgr --command asnload --filename ip2asn-combined.tsv.gz
```

Use the ASN data in a set

```
ipsetmgr --command addset --setname asnblock
ipsetmgr --command consumer --setname asnblock --consumer IPSets

ipsetmgr --command asnsetentry --asn 44477 --setname asnblock --comment "stark spammers"
ipsetmgr --command asnsetentry --asn 0 --setname asnblock --comment "block non-routed"

ipsetmgr --command apply --setname asnblock
```

Use the ASN data in a different set

```
ipsetmgr --command addset --setname asnlocal
ipsetmgr --command consumer --setname asnlocal --consumer IPSets

ipsetmgr --command asnsetentry --asn 64499 --setname asnlocal --comment "local AS ips"

ipsetmgr --command apply --setname asnlocal
```

Updating the ASN data and applying to applicable sets

```
curl -O https://iptoasn.com/data/ip2asn-combined.tsv.gz
ipsetmgr --command asnload --filename ip2asn-combined.tsv.gz --apply
```

Load the Spamhaus SBLDrop lists (repeat when needed)

```
curl -O https://www.spamhaus.org/drop/drop_v4.json
curl -O https://www.spamhaus.org/drop/drop_v6.json
ipsetmgr --command sblload --setname enemies --apply --filename drop_v4.json drop_v6.json
```

With both the ASN and SBLDrop features, the system will automatically replace existing entries with the new data.
