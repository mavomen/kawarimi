#!/usr/bin/env bash
set -euo pipefail

# drivers/k8s.sh — Kubernetes driver.
# Implements the six driver::* functions for blue-green and canary strategies.
# Mode is read from deployment state (strategy field); blue-green shifts
# traffic by patching the Service selector, canary scales stable/canary
# Deployments by replica ratio.
# Config keys:
#   K8S_NAMESPACE          Kubernetes namespace (default: default)
#   K8S_DEPLOYMENT         stable Deployment name
#   K8S_DEPLOYMENT_CANARY  canary Deployment name
#   K8S_SERVICE            Service name
#   K8S_CONTAINER          container name
#   K8S_IMAGE_STABLE       stable image
#   K8S_IMAGE_CANARY       canary image
#   K8S_REPLICAS           total replicas for canary scaling (default: 3)

readonly K8S_NAMESPACE_DEFAULT="default"
readonly K8S_REPLICAS_DEFAULT="3"

# k8s::_namespace <target> — print the Kubernetes namespace.
k8s::_namespace() {
  local target="$1" ns
  ns="$(config::get "${target}" "K8S_NAMESPACE")"
  printf '%s' "${ns:-${K8S_NAMESPACE_DEFAULT}}"
}

# k8s::_deployment <target> — print the stable Deployment name.
k8s::_deployment() {
  local target="$1" deployment
  deployment="$(config::get "${target}" "K8S_DEPLOYMENT")"
  printf '%s' "${deployment}"
}

# k8s::_deployment_canary <target> — print the canary Deployment name.
k8s::_deployment_canary() {
  local target="$1" deployment
  deployment="$(config::get "${target}" "K8S_DEPLOYMENT_CANARY")"
  printf '%s' "${deployment}"
}

# k8s::_service <target> — print the Service name.
k8s::_service() {
  local target="$1" service
  service="$(config::get "${target}" "K8S_SERVICE")"
  printf '%s' "${service}"
}

# k8s::_container <target> — print the container name.
k8s::_container() {
  local target="$1" container
  container="$(config::get "${target}" "K8S_CONTAINER")"
  printf '%s' "${container}"
}

# k8s::_image_canary <target> — print the canary image.
k8s::_image_canary() {
  local target="$1" image
  image="$(config::get "${target}" "K8S_IMAGE_CANARY")"
  printf '%s' "${image}"
}

# k8s::_replicas <target> — print the total replica count.
k8s::_replicas() {
  local target="$1" replicas
  replicas="$(config::get "${target}" "K8S_REPLICAS")"
  printf '%s' "${replicas:-${K8S_REPLICAS_DEFAULT}}"
}

# k8s::_dry_run <target> <action> — log a planned dry-run action and return 0
#   if KAWARIMI_DRY_RUN is set, otherwise return 1 to continue execution.
k8s::_dry_run() {
  local target="$1" action="$2"
  if [[ "${KAWARIMI_DRY_RUN:-0}" == "1" ]]; then
    log::info "target '${target}': [dry-run] would ${action}"
    return 0
  fi
  return 1
}

# k8s::_strategy <target> — print the deployment strategy from state.
k8s::_strategy() {
  local target="$1" strategy
  strategy="$(state::get "${target}" "strategy" 2>/dev/null || printf 'bluegreen')"
  strategy="${strategy:-bluegreen}"
  printf '%s' "${strategy}"
}

# k8s::_canary_replicas <weight> <total> — print "stable canary" replica counts.
#   Canary uses round-half-up of total * weight / 100; stable is the remainder.
k8s::_canary_replicas() {
  local weight="$1" total="$2" canary
  canary=$(( (total * weight + 50) / 100 ))
  if [[ "${canary}" -gt "${total}" ]]; then
    canary="${total}"
  fi
  printf '%s %s' "$(( total - canary ))" "${canary}"
}

# driver::deploy <target> — deploy new image to the stable Deployment.
driver::deploy() {
  local target="$1" image namespace deployment container timeout
  set +e
  k8s::_dry_run "${target}" "deploy new version"
  local dry_rc="$?"
  set -e
  if [[ "${dry_rc}" -eq 0 ]]; then
    return 0
  fi
  image="$(k8s::_image_canary "${target}")"
  namespace="$(k8s::_namespace "${target}")"
  deployment="$(k8s::_deployment "${target}")"
  container="$(k8s::_container "${target}")"
  timeout="$(config::get "${target}" "HEALTH_TIMEOUT")"
  log::info "target '${target}': deploying image ${image} to deployment ${deployment}"
  kubectl set image "deployment/${deployment}" "${container}=${image}" --namespace "${namespace}"
  kubectl rollout status "deployment/${deployment}" --namespace "${namespace}" --timeout="${timeout}s"
  state::set "${target}" "new_version" "${image}"
  log::info "target '${target}': deployed version ${image}"
  return 0
}

# driver::health <target> — readiness check via rollout status.
driver::health() {
  local target="$1" namespace deployment timeout
  set +e
  k8s::_dry_run "${target}" "health check"
  local dry_rc="$?"
  set -e
  if [[ "${dry_rc}" -eq 0 ]]; then
    return 0
  fi
  namespace="$(k8s::_namespace "${target}")"
  deployment="$(k8s::_deployment "${target}")"
  timeout="$(config::get "${target}" "HEALTH_TIMEOUT")"
  kubectl rollout status "deployment/${deployment}" --namespace "${namespace}" --timeout="${timeout}s"
  log::info "target '${target}': deployment ${deployment} is healthy"
  return 0
}

# driver::shift_traffic <target> <weight> — shift traffic weight (0-100).
#   blue-green: accepts only 0 or 100, patches the Service selector.
#   canary: scales stable/canary Deployments by replica ratio.
driver::shift_traffic() {
  local target="$1" weight="$2" strategy namespace service
  if [[ ! "${weight}" =~ ^[0-9]+$ ]] || [[ "${weight}" -lt 0 || "${weight}" -gt 100 ]]; then
    log::error "target '${target}': invalid weight '${weight}' (must be 0-100)"
    return 2
  fi
  strategy="$(k8s::_strategy "${target}")"
  set +e
  k8s::_dry_run "${target}" "shift traffic weight=${weight}"
  local dry_rc="$?"
  set -e
  if [[ "${dry_rc}" -eq 0 ]]; then
    return 0
  fi
  namespace="$(k8s::_namespace "${target}")"
  service="$(k8s::_service "${target}")"
  case "${strategy}" in
    bluegreen)
      if [[ "${weight}" -ne 0 && "${weight}" -ne 100 ]]; then
        log::error "target '${target}': blue-green shift_traffic accepts only 0 or 100, got ${weight}"
        return 2
      fi
      if [[ "${weight}" -eq 0 ]]; then
        kubectl patch service "${service}" -p '{"spec":{"selector":{"version":"stable"}}}' --namespace "${namespace}"
        log::info "target '${target}': shifted traffic to stable (weight 0)"
      else
        kubectl patch service "${service}" -p '{"spec":{"selector":{"version":"canary"}}}' --namespace "${namespace}"
        log::info "target '${target}': shifted traffic to canary (weight 100)"
      fi
      ;;
    canary)
      local deployment deployment_canary total replicas stable canary
      deployment="$(k8s::_deployment "${target}")"
      deployment_canary="$(k8s::_deployment_canary "${target}")"
      total="$(k8s::_replicas "${target}")"
      replicas="$(k8s::_canary_replicas "${weight}" "${total}")"
      stable="${replicas%% *}"
      canary="${replicas##* }"
      kubectl scale deployment "${deployment}" --replicas="${stable}" --namespace "${namespace}"
      kubectl scale deployment "${deployment_canary}" --replicas="${canary}" --namespace "${namespace}"
      log::info "target '${target}': scaled stable=${stable} canary=${canary} at weight ${weight}"
      ;;
    *)
      log::error "target '${target}': unknown strategy '${strategy}'"
      return 2
      ;;
  esac
  return 0
}

# driver::finalize <target> — mark deployment complete.
driver::finalize() {
  local target="$1"
  set +e
  k8s::_dry_run "${target}" "finalize deployment"
  local dry_rc="$?"
  set -e
  if [[ "${dry_rc}" -eq 0 ]]; then
    return 0
  fi
  state::phase "${target}" "promoted"
  log::info "target '${target}': deployment finalized"
  return 0
}

# driver::rollback <target> — restore previous version.
driver::rollback() {
  local target="$1" strategy namespace service
  set +e
  k8s::_dry_run "${target}" "rollback traffic to previous version"
  local dry_rc="$?"
  set -e
  if [[ "${dry_rc}" -eq 0 ]]; then
    return 0
  fi
  strategy="$(k8s::_strategy "${target}")"
  namespace="$(k8s::_namespace "${target}")"
  service="$(k8s::_service "${target}")"
  case "${strategy}" in
    bluegreen|"")
      kubectl patch service "${service}" -p '{"spec":{"selector":{"version":"stable"}}}' --namespace "${namespace}"
      log::info "target '${target}': rolled back traffic to stable"
      ;;
    canary)
      local deployment deployment_canary total
      deployment="$(k8s::_deployment "${target}")"
      deployment_canary="$(k8s::_deployment_canary "${target}")"
      total="$(k8s::_replicas "${target}")"
      kubectl scale deployment "${deployment}" --replicas="${total}" --namespace "${namespace}"
      kubectl scale deployment "${deployment_canary}" --replicas=0 --namespace "${namespace}"
      log::info "target '${target}': rolled back canary to zero replicas"
      ;;
    *)
      kubectl patch service "${service}" -p '{"spec":{"selector":{"version":"stable"}}}' --namespace "${namespace}"
      ;;
  esac
  return 0
}

# driver::current_version <target> — print currently active version.
driver::current_version() {
  local target="$1" version
  version="$(state::get "${target}" "new_version" 2>/dev/null || printf '')"
  if [[ -z "${version}" ]]; then
    version="$(k8s::_image_canary "${target}")"
  fi
  printf '%s\n' "${version}"
  return 0
}
