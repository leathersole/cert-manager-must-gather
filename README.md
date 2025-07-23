# cert-manager-must-gather
A client tool for gathering cert-manager information in a OpenShift cluster 

cert-manager must-gather
=================

`cert-manager must-gather` is a tool built on top of [OpenShift must-gather](https://github.com/openshift/must-gather) that expands its capabilities to gather cert-manager information.

### Usage
```sh
oc adm must-gather --image=quay.io/leathersole/cert-manager-must-gather:0.0.2
```

The command above will create a local directory with a dump of the cert-manager state. Note that this command will only get data related to the cert-manager part of the OpenShift cluster.

You will get a dump of:
- The cert-manager Operator namespace (and its children objects)
- All cert-manager CRD's definitions
- All cert-manager CRD's objects (Certificate in a given namespace, etc)

In order to get data about other parts of the cluster (not specific to cert-manager) you should run just `oc adm must-gather` (without passing a custom image). Run `oc adm must-gather -h` to see more options.
