# Networking and exposure

The design detail behind [ADR 0001](adr/0001-multi-cloud-secure-kubernetes.md),
decisions D11 (networking built for zone failure) and D14 (no public
interfaces). The ADR records the decisions: three zones, egress that survives a
zone, egress filtering through an optional next hop, and nothing the catalog
creates reachable from the internet. This note records how the components meet
them, with the per-cloud facts they rest on. It can change as the components are
built, but a change that contradicts those decisions needs a new ADR.

## Zone-redundant egress

- **AWS:** one NAT gateway per zone, each zone's subnets routed to their
  own. A single shared NAT gateway would take down egress for every zone
  when its zone fails.
- **Azure:** AKS Automatic runs in the catalog's own virtual network (its
  custom virtual network option), not the managed one, so that egress,
  private endpoints and flow logs are the network component's. One
  **StandardV2** NAT gateway with StandardV2 public IPs is attached to the
  node subnets. StandardV2 is zone-redundant by default: Azure spreads it
  across every zone in the region, and `zones` must be left unset (azurerm
  `azurerm_nat_gateway` supports `StandardV2` from 4.67.0, inside the
  `~> 5.16` pin). Node subnets therefore don't need to be split per zone for
  egress. (Checked 2026-12-14.)
  - Microsoft lists a user-assigned NAT gateway as an option for AKS
    Automatic on a custom virtual network. That it accepts a **StandardV2**
    gateway is unverified, and is the first check in PR 5.
  - In regions without StandardV2 (currently Canada East, India South
    Central, Sweden South and West India), zone-redundant egress would need
    one zonal Standard gateway per zone and the nodes pinned to each zone's
    subnet, and AKS Automatic has no node pools to pin. The catalog
    therefore doesn't deploy AKS in those regions.
- **GCP:** Cloud NAT is a regional service and needs no per-zone copies.

## Egress next hop

`egress.next_hop` replaces the NAT default route with the adopter's
firewall or transit network: a route to a transit gateway or firewall
endpoint on AWS, a user-defined route on Azure, a route to an internal load
balancer on GCP. With a next hop set, the private endpoints below still
carry the cloud services' traffic.

On AWS (`aws/network`), a next hop is one of two things, and either way the
component creates no NAT gateway, internet gateway or public address:

- `transit_gateway_id`: the component attaches the VPC to it, through the
  endpoint subnets. If the gateway belongs to another account and doesn't
  accept attachments automatically, the first apply stops at the routes;
  accept the attachment and apply again. The return route to this VPC is the
  adopter's.
- `vpc_endpoint_ids`: a Network Firewall or Gateway Load Balancer endpoint in
  this VPC for each zone, by zone name. The endpoints need the VPC to exist, so
  they're set on a second apply. The firewall's own way out is the adopter's.

## Private access to cloud services

AWS VPC endpoints (ECR, S3, KMS, CloudWatch Logs, STS), Azure Private
Endpoints (ACR, Key Vault, Storage) and GCP Private Google Access. On AWS,
`additional_interface_endpoints` adds others, such as `secretsmanager`.

## Addressing and subnets

- Each stack sets its network's range, and `atmos catalog lint` fails if a
  catalog-owned network overlaps any other network in the deploy stacks, in
  any region (`stacks/schemas/opa/ci/cidrs.rego`). It can't see networks
  outside the stacks, such as an office or a peer's. Two legacy `vpc`
  components may still share a range.
- On AWS, the VPC CNI gives pods VPC addresses, so node subnets are sized
  for pods (or use prefix delegation). AKS uses Azure CNI Overlay and GKE
  uses VPC-native secondary ranges, which keep pod addresses out of the
  subnet.
- `aws/network` takes a private `vpc_cidr` from /16 to /19 and cuts it into
  eighths, so adding a zone never moves another zone's subnets:

  | Part | Use | In 10.20.0.0/16 |
  |---|---|---|
  | eighths 0-5 | node subnets, one per zone | /19 each, from 10.20.0.0/19 |
  | eighth 6 | free | 10.20.192.0/19 |
  | eighth 7, its eighths 0-5 | endpoint subnets, one per zone | /22 each, from 10.20.224.0/22 |
  | eighth 7, its last eighth | NAT subnets, one per zone | /25 each, from 10.20.252.0/25 |

  It uses the region's first `zone_count` zones by name, leaving out the three
  where EKS can't place a cluster (`use1-az3`, `usw1-az2` and `cac1-az3`; AWS's
  documentation, checked 2026-12-18).
- Subnets carry what each cloud's load-balancer integration needs (on AWS,
  the `kubernetes.io/role/internal-elb` tag), so internal load balancers
  span every zone. No subnet carries the `kubernetes.io/role/elb` tag that
  marks subnets for internet-facing load balancers.

## No public interfaces

### The cluster API

- **EKS:** public endpoint access off, private access on.
- **AKS Automatic:** a private cluster, with the API server VNet
  integration it already uses.
- **GKE Autopilot:** the private endpoint, with the DNS-based endpoint off.

### Internal Gateways

Upstream ingress-nginx is retired and AKS's managed NGINX has moved to the
Gateway API (checked 2026-12-15), so the catalog doesn't use `Ingress`:

- **EKS Auto Mode:** its Gateway API support (`eks.amazonaws.com/gateway-alb`
  for HTTP, NLB for TCP, since the 2026-10-26 release), internal scheme;
- **AKS Automatic:** application routing's Gateway API implementation (the
  `approuting-istio` class, the default for new Automatic clusters from
  AKS 1.36), on an internal load balancer;
- **GKE Autopilot:** the `gke-l7-rilb` class, the regional internal
  Application Load Balancer.

TLS certificates come from ACM, Key Vault (synced by the application
routing operator) or Certificate Manager.

### Unconfirmed parts

Checked in PRs 3 and 5 against AWS's and Microsoft's documentation
(checked 2026-12-15):

- attaching an ACM certificate to an Auto Mode Gateway listener, with the
  documented Ingress path (`IngressClassParams.certificateARNs`) as an
  exception if it isn't supported;
- Key Vault certificate sync on the Azure Gateway path.

### Internet-facing edges

An adopter's edge reaches the internal Gateway over AWS PrivateLink, Azure
Private Link Service or GCP Private Service Connect.

### Storage and secret stores

S3 Block Public Access on every bucket, no `allUsers` or
`allAuthenticatedUsers` on GCS, and blob public access off on Azure.

- **AWS:** every bucket the catalog creates, replicas included, has a
  bucket policy that denies requests not coming through a VPC endpoint the
  adopter's account owns (`aws:VpceAccount`), so the gateway endpoint in
  each region and a DR network rebuilt elsewhere both work. AWS services
  that write to the bucket (flow logs, CloudTrail), the replication role and
  the break-glass role are exempt; S3 replication calls come from outside
  any VPC. The state bucket gets the policy on a second apply, once
  `aws/network` exists (ADR D14). On the other buckets the policy covers
  objects (get, put, delete), not the bucket's settings, which IAM still
  guards: `aws/network` creates the endpoint itself, so whoever applies it
  first has none to come through, and a deny on every action would lock them
  out of the bucket. Athena queries on the flow logs must be started through a
  VPC endpoint too; the console, from outside, is refused.
- **Azure:** storage accounts and Key Vaults turn public network access off
  and use private endpoints.
- **GCP:** GCS is reachable with credentials only, because restricting it
  to the network needs VPC Service Controls and so a Google Cloud
  organization. The optional `vpc_service_controls` input adds a service
  perimeter where the adopter has one (ADR D14).

### What the rules check

- **Plan rules:** a public cluster endpoint, GKE's DNS-based endpoint, an
  internet-facing ALB or NLB, a public load balancer frontend, GKE's
  external Gateway classes, a public IP on anything but a NAT gateway,
  storage or Key Vault public access, an S3 bucket without the
  `aws:VpceAccount` condition and its exemptions, and a Gateway listener
  without TLS 1.2 or later.
- **Gatekeeper:** `Ingress` objects, `LoadBalancer` Services (Gateways
  create their own), `NodePort` Services, Gateways outside the catalog's
  namespace, and routes that attach to anything else.
