#!/bin/bash
# Copyright 2024 Red Hat, Inc.
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#     http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.

# shellcheck disable=SC2086
# Word splitting of the resource/namespace list variables is intentional
# throughout this script: each loop iterates over the whitespace-separated
# items produced by the oc commands below.

BASE_COLLECTION_PATH="/must-gather"

# make sure we honor --since and --since-time args passed to oc must-gather
# since OCP 4.16
get_log_collection_args() {
  # validation of MUST_GATHER_SINCE and MUST_GATHER_SINCE_TIME is done by the
  # caller (oc adm must-gather) so it's safe to use the values as they are.
  log_collection_args=""

  if [ -n "${MUST_GATHER_SINCE:-}" ]; then
    log_collection_args=--since="${MUST_GATHER_SINCE}"
  fi
  if [ -n "${MUST_GATHER_SINCE_TIME:-}" ]; then
    log_collection_args=--since-time="${MUST_GATHER_SINCE_TIME}"
  fi
}

# Get the CRDs that belong to cert-manager (any *.cert-manager.io CRD,
# including trust.cert-manager.io and policy.cert-manager.io).
# Discovery is dynamic, so CRDs added after this script was written
# (Bundles, CertificateRequestPolicies, ...) are picked up automatically.
function getCRDs() {
  local result=()
  local output
  output=$(oc get crds -o custom-columns=NAME:metadata.name --no-headers 2>/dev/null | grep 'cert-manager\.io')
  for crd in ${output}; do
    result+=("${crd}")
  done

  echo "${result[@]}"
}

# Get the namespace that runs the cert-manager pods (any pod labelled
# app=cert-manager). Works for the Red Hat cert-manager-operator, the
# upstream jetstack OLM operator and Helm installs. Empty when no such pod
# exists.
function getCertManagerPodNamespace() {
  oc get pods --all-namespaces -l app=cert-manager -o jsonpath="{.items[0].metadata.namespace}" 2>/dev/null
}

# Gets the namespace(s) where a cert-manager ClusterServiceVersion is actually
# installed, as opposed to a namespace where OLM merely "Copied" the CSV for
# visibility (which happens in every namespace when the operator is installed
# cluster-scoped, e.g. via an AllNamespaces OperatorGroup). Covers both the
# Red Hat cert-manager-operator CSV and the upstream jetstack cert-manager CSV.
function getCertManagerOperatorNamespaces() {
  local result=()
  local entries

  entries=$(oc get csv --all-namespaces -o custom-columns=NAMESPACE:.metadata.namespace,NAME:.metadata.name,REASON:.status.reason --no-headers 2>/dev/null | grep -E "^\S+[[:space:]]+cert-manager(-operator)?\.")
  while read -r namespace name reason; do
    if [ -n "${namespace}" ] && [ "${reason}" != "Copied" ]; then
      result+=" ${namespace} "
    fi
  done <<< "${entries}"

  echo "$(unique ${result[@]})"
}

# Get the namespaces that hold cert-manager custom resources.
# $1: whitespace-separated list of cert-manager CRD names
function getCertManagerNamespaces() {
  local crds="${1}"
  local result=()

  for crd in ${crds}; do
    local namespaces
    namespaces=$(oc get ${crd} --all-namespaces -o jsonpath='{.items[*].metadata.namespace}' 2>/dev/null)
    for namespace in ${namespaces}; do
      result+=" ${namespace} "
    done
  done

  echo "$(unique ${result[@]})"
}

# Get the cluster-scoped cert-manager CRDs (e.g. clusterissuers, bundles,
# certificaterequestpolicies) among the given CRDs, so their custom resources
# can be inspected explicitly instead of relying on the
# "<cluster-scoped CRD> -n <ns>" side effect of oc adm inspect (which needs
# some namespaced cert-manager CR to exist first).
# $1: whitespace-separated list of cert-manager CRD names
function getClusterScopedCRDs() {
  local crds="${1}"
  local result=""
  local scope

  for crd in ${crds}; do
    scope=$(oc get crd "${crd}" -o jsonpath='{.spec.scope}' 2>/dev/null)
    if [ "${scope}" = "Cluster" ]; then
      result+="${crd} "
    fi
  done

  echo "${result}"
}

function version() {
  if [[ -n $CERT_MANAGER_MUST_GATHER_VERSION ]] ; then
    echo "${CERT_MANAGER_MUST_GATHER_VERSION}"
  else
    echo "0.0.0-unknown"
  fi
}

# Inspect given resource in given namespace (optional)
# It's using 'oc adm inspect' which will get debug information for given and
# related resources. Including pod logs.
# Since OCP 4.16 it honors '--since' and '--since-time' args
function inspect() {
  local resource ns
  resource=$1
  ns=$2

  echo
  if [ -n "$ns" ]; then
    echo "Inspecting resource ${resource} in namespace ${ns}"
    # it's here just to make the linter happy (we have to use double quotes arround the variable)
    if [ -n "${log_collection_args}" ]
    then
      oc adm inspect "${log_collection_args}" "--dest-dir=${BASE_COLLECTION_PATH}" "${resource}" -n "${ns}"
    else
      oc adm inspect "--dest-dir=${BASE_COLLECTION_PATH}" "${resource}" -n "${ns}"
    fi
  else
    echo "Inspecting resource ${resource}"
    # it's here just to make the linter happy
    if [ -n "${log_collection_args}" ]
    then
      oc adm inspect "${log_collection_args}" "--dest-dir=${BASE_COLLECTION_PATH}" "${resource}"
    else
      oc adm inspect "--dest-dir=${BASE_COLLECTION_PATH}" "${resource}"
    fi
  fi
}

# Inspect a namespace (standard resources with pod logs), every cert-manager
# CRD in it, and the roles/rolebindings/network attachment definitions.
# $1: namespace
# $2: whitespace-separated list of cert-manager CRD names
function inspectNamespace() {
  local ns="${1}"
  local crds="${2}"

  inspect "ns/$ns"
  for crd in ${crds}; do
    inspect "$crd" "$ns"
  done
  inspect net-attach-def,roles,rolebindings "$ns"
}

# Function that sorts and reduces a list to unique values
function unique() {
  local list="${*}"
  echo "${list}" | tr ' ' '\n' | sort -u | tr '\n' ' '
}

function main() {
  local crds
  echo
  echo "Executing cert-manager gather script"
  echo

  versionFile="${BASE_COLLECTION_PATH}/version"
  echo "cert-manager/must-gather" > "$versionFile"
  version >> "$versionFile"

  # set global variable which is used when calling 'oc adm inspect'
  get_log_collection_args

  # cert-manager CRDs, discovered dynamically
  crds="$(getCRDs)"

  # Namespaces where the cert-manager operator actually runs: the operator
  # pod (Red Hat operator, upstream OLM operator and Helm installs) plus the
  # namespace(s) holding a non-"Copied" cert-manager(-operator) CSV (covers
  # AllNamespaces installs into e.g. openshift-operators).
  operatorNamespaces="$(getCertManagerPodNamespace) $(getCertManagerOperatorNamespaces)"
  operatorNamespaces="$(unique ${operatorNamespaces})"

  if [ -z "${operatorNamespaces// /}" ]; then
    echo "WARNING: could not detect any cert-manager operator namespace (no pods labelled app=cert-manager, no installed cert-manager(-operator) CSV)"
  fi

  # Operator namespace(s): full namespace inspection (includes pod logs),
  # ClusterServiceVersions, and OLM resources (Subscription, InstallPlan, CSV,
  # OperatorGroup, OperatorCondition, CatalogSource, Operator, OLMConfig).
  # "oc adm inspect ns/<ns>" does not collect operators.coreos.com resources.
  for namespace in ${operatorNamespaces}; do
    inspect "ns/${namespace}"
    inspect clusterserviceversion "${namespace}"
    inspect "olm" "${namespace}"
  done

  inspect nodes
  # ClusterVersion state, so the OpenShift version is known without running
  # the default must-gather image alongside this one.
  inspect "ns/openshift-cluster-version"

  # cert-manager-related ClusterRoles/ClusterRoleBindings. The label
  # selectors cover the Red Hat cert-manager-operator and Helm installs
  # (app.kubernetes.io/instance=cert-manager) and the OLM-generated RBAC of
  # both the Red Hat and the upstream jetstack CSVs.
  rbacResources=""
  for namespace in ${operatorNamespaces}; do
    rbacResources+="$(oc get clusterroles,clusterrolebindings -l "operators.coreos.com/cert-manager.${namespace}" -oname 2>/dev/null) "
    rbacResources+="$(oc get clusterroles,clusterrolebindings -l "operators.coreos.com/cert-manager-operator.${namespace}" -oname 2>/dev/null) "
  done
  rbacResources+="$(oc get clusterroles,clusterrolebindings -l app.kubernetes.io/instance=cert-manager -oname 2>/dev/null) "
  for r in $(unique "${rbacResources}"); do
    inspect "$r"
  done

  # inspect all cert-manager.io CRD definitions
  for crd in ${crds}; do
    inspect "crd/${crd}"
  done

  # Collect every custom resource of the cluster-scoped cert-manager CRDs
  # (e.g. ClusterIssuer, Bundle, CertificateRequestPolicy) explicitly, so
  # they are gathered even when no namespaced cert-manager CR exists.
  for crd in $(getClusterScopedCRDs "${crds}"); do
    inspect "${crd}"
  done

  # Namespaces holding cert-manager custom resources: standard resources
  # (with pod logs) plus every cert-manager CR in each namespace.
  certManagerNamespaces="$(getCertManagerNamespaces "${crds}")"
  for namespace in ${certManagerNamespaces}; do
    inspectNamespace "${namespace}" "${crds}"
  done;

  echo
  echo
  echo "Done"
  echo
}

main "$@"
