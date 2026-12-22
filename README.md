# cert-manager-must-gather
A client tool for gathering cert-manager information in an OpenShift cluster

cert-manager must-gather
========================

`cert-manager must-gather` is a tool built on top of [OpenShift must-gather](https://github.com/openshift/must-gather) that expands its capabilities to gather cert-manager information.

### Usage
```sh
oc adm must-gather --image=quay.io/leathersole/cert-manager-must-gather:0.0.3
```

The command above will create a local directory with a dump of the cert-manager state. Note that this command will only get data related to the cert-manager part of the OpenShift cluster.

You will get a dump of:
- The cert-manager operator namespace(s) (and their children objects, including pod logs)
- OLM resources for the operator namespace(s) (Subscription, InstallPlan, ClusterServiceVersion, OperatorGroup, OperatorCondition, CatalogSource, Operator, OLMConfig) — `oc adm inspect ns/<ns>` does not collect these
- All cert-manager CRD definitions (any `*.cert-manager.io` CRD, discovered dynamically, including `trust.cert-manager.io` and `policy.cert-manager.io`)
- All cert-manager CRs in every namespace that holds them, plus cluster-scoped CRs (`ClusterIssuer`, `Bundle`, `CertificateRequestPolicy`) even when no namespaced CR exists
- cert-manager-related ClusterRoles and ClusterRoleBindings (selectors cover the Red Hat cert-manager-operator, the upstream jetstack OLM operator and Helm installs)
- Nodes and the `openshift-cluster-version` namespace (so the OpenShift version is known from this dump alone)

The operator namespace is detected both via the cert-manager pods (`app=cert-manager`) and via the ClusterServiceVersion that is actually installed (status `InstallSucceeded` etc., not `Copied`), so AllNamespaces installs into e.g. `openshift-operators` are covered too.

### Recommended combined usage

For Kuadrant / RHCL investigations run this image together with the Kuadrant, istio and Gateway API images:

```sh
oc adm must-gather \
  --image=registry.redhat.io/openshift-service-mesh/istio-must-gather-rhel9:<OSSM operator version> \
  --image=quay.io/leathersole/kuadrant-must-gather:0.0.3 \
  --image=quay.io/leathersole/cert-manager-must-gather:0.0.3 \
  --image=quay.io/leathersole/gateway-api-must-gather:0.0.2
```

- The istio image version must match the installed Service Mesh operator version — the operator CSV's major.minor, e.g. operator `3.1.13` → `:3.1`. Look it up with:

  ```sh
  oc get csv -A | grep -m1 servicemeshoperator
  # or, printing just the image tag:
  oc get csv -A -o custom-columns='N:.metadata.name,V:.spec.version' --no-headers \
    | awk '$1 ~ /^servicemeshoperator/ {split($2,v,"."); print v[1]"."v[2]; exit}'
  ```

  (`-A` finds the operator regardless of install namespace, e.g. `openshift-operators` as well as `istio-system`. If more than one Service Mesh operator is installed, match the one managing the mesh under investigation.)
- When any `--image` is passed, the default must-gather image is NOT executed. For platform-level diagnostics (CVO, ClusterOperators, audit logs, ...) run a plain `oc adm must-gather` separately.

### Security note

Secrets are gathered via `oc adm inspect`, which elides secret data: every data key except the public certificate keys (`tls.crt`, `ca.crt`, `service-ca.crt`) is replaced with a byte-count placeholder such as `1704 bytes long` (`elideSecret` in openshift/oc), and the `openshift.io/token-secret.value` annotation is cleared. Private keys and tokens therefore never appear in the dump.

The output still contains confidential material, though: pod logs (current and previous), ConfigMaps and cert-manager custom resources are written as-is, and public certificate chains are kept in full on purpose. Treat the output directory as confidential.

In order to get data about other parts of the cluster you should run just `oc adm must-gather` (without passing a custom image). Run `oc adm must-gather -h` to see more options.
