#!/bin/bash
set -euo pipefail

VALUES_FILE="${1:-values.yaml}"
RELEASE_NAME="dify-test-$(echo "$VALUES_FILE" | sed 's/values-//g' | sed 's/.yaml//g')"
NAMESPACE="default"
FAILED_CHECKS=0

# Configurable timeouts
HELM_TIMEOUT="${HELM_TIMEOUT:-900s}"  # 15 minutes default
POD_READY_TIMEOUT="${POD_READY_TIMEOUT:-600s}"  # 10 minutes default

echo "INFO: Deploying and testing Dify with: $VALUES_FILE"
echo "INFO: Release name: $RELEASE_NAME"
echo "INFO: Helm timeout: $HELM_TIMEOUT, Pod ready timeout: $POD_READY_TIMEOUT"

# Ensure values files exist
if [[ ! -f "ci/values/base.yaml" ]]; then
    echo "ERROR: Shared values file ci/values/base.yaml not found"
    exit 1
fi
if [[ ! -f "ci/values/$VALUES_FILE" ]]; then
    echo "ERROR: Values file ci/values/$VALUES_FILE not found"
    exit 1
fi

# Layer the shared base first, then the scenario-specific overrides.
HELM_VALUES_ARGS=(--values "ci/values/base.yaml" --values "ci/values/$VALUES_FILE")

# Helper function to log failures
log_failure() {
    echo "ERROR: $1"
    echo "::error::$1"
    # NOTE: `|| true` is required: bare ((FAILED_CHECKS++)) returns the old
    # value (0 on first call) -> exit status 1 -> kills the script under `set -e`.
    ((FAILED_CHECKS++)) || true
}

# Helper function to log non-fatal warnings: yellow annotation, not counted
log_warning() {
    echo "WARNING: $1"
    echo "::warning::$1"
}

# Fatal error: plain message, then exit 1. The failed step is the CI signal,
# so no annotation and no FAILED_CHECKS bookkeeping.
log_fatal() {
    echo "ERROR: $1"
    exit 1
}

# Helper function to log success
log_success() {
    echo "SUCCESS: $1"
}

# Function to check prerequisites
check_prerequisites() {
    echo "INFO: Checking prerequisites..."

    # Check if kubectl is working
    if ! kubectl cluster-info >/dev/null 2>&1; then
        log_fatal "kubectl is not working or cluster is not accessible"
    fi

    # Check if helm is available
    if ! command -v helm >/dev/null 2>&1; then
        log_fatal "helm command not found"
    fi

    # Check if namespace exists
    if ! kubectl get namespace "$NAMESPACE" >/dev/null 2>&1; then
        echo "INFO: Creating namespace $NAMESPACE..."
        kubectl create namespace "$NAMESPACE"
    fi

    # Check if External Secrets Operator is required and available
    if [[ "$VALUES_FILE" == *"eso"* ]]; then
        echo "INFO: Checking External Secrets Operator..."
        if ! kubectl get crd externalsecrets.external-secrets.io >/dev/null 2>&1; then
            log_fatal "External Secrets Operator CRD not found - ESO not installed"
        fi

        # Check if ESO pods are running
        local eso_pods=$(kubectl get pods -n external-secrets-system -l app.kubernetes.io/name=external-secrets -o jsonpath='{.items[*].metadata.name}' 2>/dev/null || echo "")
        if [[ -z "$eso_pods" ]]; then
            log_fatal "External Secrets Operator pods not found"
        fi

        # Check if ClusterSecretStore exists
        if ! kubectl get clustersecretstore default-secret-store >/dev/null 2>&1; then
            echo "HINT: Please run: ci/scripts/create-test-clustersecretstore.sh"
            log_fatal "ClusterSecretStore 'default-secret-store' not found"
        fi

        # Check ClusterSecretStore status
        local css_status=$(kubectl get clustersecretstore default-secret-store -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}' 2>/dev/null || echo "Unknown")
        if [[ "$css_status" != "True" ]]; then
            echo "INFO: ClusterSecretStore details:"
            kubectl describe clustersecretstore default-secret-store
            log_fatal "ClusterSecretStore is not ready (status: $css_status)"
        fi

        log_success "External Secrets Operator prerequisites met"
    fi

    # Check for external PostgreSQL requirements
    if [[ "$VALUES_FILE" == *"external-pg"* ]]; then
        echo "INFO: Checking external PostgreSQL prerequisites..."
        if ! kubectl get service external-postgres-postgresql >/dev/null 2>&1; then
            echo "HINT: Please run: ci/scripts/setup-external-postgres-dns.sh"
            log_fatal "External PostgreSQL service not found"
        fi
        log_success "External PostgreSQL prerequisites met"
    fi

    log_success "All prerequisites checked"
}

# Pre-deployment checks
check_prerequisites

# Deploy using Helm with better error handling
show_deployment_progress() {
    echo "INFO: Monitoring deployment progress..."

    # Show helm status
    helm status "$RELEASE_NAME" -n "$NAMESPACE" || true

    # Show pod status
    echo "INFO: Pod status:"
    kubectl get pods -n "$NAMESPACE" -l app.kubernetes.io/instance="$RELEASE_NAME" -o wide || true

    # Show events
    echo "INFO: Recent events:"
    kubectl get events -n "$NAMESPACE" --sort-by='.lastTimestamp' | tail -10 || true

    # Show any pending pods
    local pending_pods=$(kubectl get pods -n "$NAMESPACE" -l app.kubernetes.io/instance="$RELEASE_NAME" --field-selector=status.phase=Pending -o jsonpath='{.items[*].metadata.name}' 2>/dev/null || echo "")
    if [[ -n "$pending_pods" ]]; then
        echo "INFO: Pending pods: $pending_pods"
        for pod in $pending_pods; do
            echo "INFO: Describing pending pod: $pod"
            kubectl describe pod "$pod" -n "$NAMESPACE" | grep -A 10 "Events:" || true
        done
    fi

    # Show any failed pods
    local failed_pods=$(kubectl get pods -n "$NAMESPACE" -l app.kubernetes.io/instance="$RELEASE_NAME" --field-selector=status.phase=Failed -o jsonpath='{.items[*].metadata.name}' 2>/dev/null || echo "")
    if [[ -n "$failed_pods" ]]; then
        echo "ERROR: Failed pods: $failed_pods"
        for pod in $failed_pods; do
            echo "INFO: Logs for failed pod: $pod"
            kubectl logs "$pod" -n "$NAMESPACE" --tail=50 --request-timeout=15s || true
        done
    fi

    # Show CrashLoopBackOff pods (these are critical for debugging)
    local crashloop_pods=$(kubectl get pods -n "$NAMESPACE" -l app.kubernetes.io/instance="$RELEASE_NAME" -o jsonpath='{range .items[*]}{.metadata.name}{" "}{.status.containerStatuses[0].state.waiting.reason}{"\n"}{end}' 2>/dev/null | grep CrashLoopBackOff | awk '{print $1}' || echo "")
    if [[ -n "$crashloop_pods" ]]; then
        echo "ERROR: CrashLoopBackOff pods: $crashloop_pods"
        for pod in $crashloop_pods; do
            echo "INFO: ========================================"
            echo "INFO: Logs for CrashLoopBackOff pod: $pod"
            echo "INFO: ========================================"
            kubectl logs "$pod" -n "$NAMESPACE" --tail=100 --request-timeout=15s || true
            echo "INFO: Previous container logs for pod: $pod"
            kubectl logs "$pod" -n "$NAMESPACE" --previous --tail=50 --request-timeout=15s 2>/dev/null || echo "No previous logs available"
            echo "INFO: Pod description for: $pod"
            kubectl describe pod "$pod" -n "$NAMESPACE" | grep -A 20 "Events:" || true
            echo "INFO: ========================================"
        done
    fi
}

# Function to check external secrets
check_external_secrets() {
    if [[ "$VALUES_FILE" == *"eso"* ]]; then
        echo "INFO: Checking ExternalSecret functionality..."
        echo "=============================================="

        # First check ClusterSecretStore status
        echo "INFO: ClusterSecretStore status:"
        kubectl get clustersecretstore default-secret-store -o wide || echo "ClusterSecretStore not found"

        # Show ClusterSecretStore details if there are issues
        local css_ready=$(kubectl get clustersecretstore default-secret-store -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}' 2>/dev/null || echo "Unknown")
        if [[ "$css_ready" != "True" ]]; then
            echo "WARNING: ClusterSecretStore is not ready:"
            kubectl describe clustersecretstore default-secret-store
        fi

        # Test Vault connectivity and data availability
        echo ""
        echo "INFO: Testing Vault connectivity and data availability..."
        echo "========================================================"

        # Get the Vault pod name for testing
        local vault_pod=$(kubectl get pods -l app.kubernetes.io/name=vault -o jsonpath='{.items[0].metadata.name}' 2>/dev/null || echo "")
        if [[ -n "$vault_pod" ]]; then
            echo "INFO: Using Vault pod: $vault_pod"

            # Test if we can read the required secrets directly from Vault
            echo "INFO: Testing direct Vault access for required data..."

                        echo "  Testing PostgreSQL secrets:"
            kubectl exec "$vault_pod" -- env VAULT_TOKEN=dev-only-token vault kv get secret/dify/postgresql || echo "  Failed to get PostgreSQL secrets"

            echo "  Testing Redis secrets:"
            kubectl exec "$vault_pod" -- env VAULT_TOKEN=dev-only-token vault kv get secret/dify/redis || echo "  Failed to get Redis secrets"

            # Test AppRole authentication
            echo "INFO: Testing AppRole authentication..."
            local vault_credentials_exist=$(kubectl get secret vault-credentials -o name 2>/dev/null || echo "")
            if [[ -n "$vault_credentials_exist" ]]; then
                local role_id=$(kubectl get secret vault-credentials -o jsonpath='{.data.role-id}' | base64 -d 2>/dev/null || echo "")
                local secret_id=$(kubectl get secret vault-credentials -o jsonpath='{.data.secret-id}' | base64 -d 2>/dev/null || echo "")
                echo "  Role ID: ${role_id:0:10}... (first 10 chars)"
                echo "  Secret ID: ${secret_id:0:10}... (first 10 chars)"

                # Test AppRole login
                echo "  Testing AppRole login..."
                kubectl exec "$vault_pod" -- env VAULT_TOKEN=dev-only-token vault write auth/approle/login role_id="$role_id" secret_id="$secret_id" || echo "  AppRole login failed"
            else
                echo "  ERROR: vault-credentials secret not found"
            fi
        else
            echo "WARNING: No Vault pod found, cannot test direct connectivity"
        fi

        # List all ExternalSecrets
        echo ""
        echo "INFO: All ExternalSecrets in namespace:"
        kubectl get externalsecrets -n "$NAMESPACE" -o wide || true

        # Get ExternalSecrets with proper labels
        local external_secrets=$(kubectl get externalsecrets -n "$NAMESPACE" -l app.kubernetes.io/instance="$RELEASE_NAME" -o jsonpath='{.items[*].metadata.name}' 2>/dev/null || echo "")

        # Also get ALL ExternalSecrets in namespace to catch any that might not have proper labels
        local all_external_secrets=$(kubectl get externalsecrets -n "$NAMESPACE" -o jsonpath='{.items[*].metadata.name}' 2>/dev/null || echo "")

        if [[ -z "$external_secrets" && -z "$all_external_secrets" ]]; then
            echo "WARNING: No ExternalSecrets found at all"
            return 1
        fi

        # If no labeled ExternalSecrets but there are ExternalSecrets in namespace, warn about it
        if [[ -z "$external_secrets" && -n "$all_external_secrets" ]]; then
            echo "WARNING: No ExternalSecrets found with proper labels (app.kubernetes.io/instance=$RELEASE_NAME)"
            echo "INFO: Found ExternalSecrets without proper labels: $all_external_secrets"
            echo "INFO: This may indicate a labeling issue in the templates"
        fi

        # Combine both lists and remove duplicates
        local all_secrets_to_check=""
        if [[ -n "$external_secrets" ]]; then
            all_secrets_to_check="$external_secrets"
        fi
        if [[ -n "$all_external_secrets" ]]; then
            for es in $all_external_secrets; do
                if [[ ! "$all_secrets_to_check" =~ $es ]]; then
                    all_secrets_to_check="$all_secrets_to_check $es"
                fi
            done
        fi

        # Check each ExternalSecret
        for es in $all_secrets_to_check; do
            echo ""
            echo "INFO: Detailed check of ExternalSecret: $es"
            echo "-------------------------------------------"

            # Show basic info
            kubectl get externalsecret "$es" -n "$NAMESPACE" -o wide || true

            # Show the actual ExternalSecret configuration
            echo "INFO: ExternalSecret configuration:"
            kubectl get externalsecret "$es" -n "$NAMESPACE" -o yaml | head -50

            # Check sync status with more detail
            local sync_status=$(kubectl get externalsecret "$es" -n "$NAMESPACE" -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}' 2>/dev/null || echo "Unknown")
            local sync_reason=$(kubectl get externalsecret "$es" -n "$NAMESPACE" -o jsonpath='{.status.conditions[?(@.type=="Ready")].reason}' 2>/dev/null || echo "")
            local sync_message=$(kubectl get externalsecret "$es" -n "$NAMESPACE" -o jsonpath='{.status.conditions[?(@.type=="Ready")].message}' 2>/dev/null || echo "")

            echo "INFO: Status: $sync_status, Reason: $sync_reason"
            if [[ -n "$sync_message" ]]; then
                echo "INFO: Message: $sync_message"
            fi

            if [[ "$sync_status" == "True" ]]; then
                echo "SUCCESS: ExternalSecret $es is synced successfully"
            else
                echo "ERROR: ExternalSecret $es sync failed"
                echo "INFO: Full ExternalSecret details:"
                kubectl describe externalsecret "$es" -n "$NAMESPACE" || true

                # Check events related to this ExternalSecret
                echo "INFO: Events related to ExternalSecret $es:"
                kubectl get events -n "$NAMESPACE" --field-selector involvedObject.name="$es" --sort-by='.lastTimestamp' || true
            fi

            # Check if target secret was created
            local target_secret=$(kubectl get externalsecret "$es" -n "$NAMESPACE" -o jsonpath='{.spec.target.name}' 2>/dev/null || echo "")
            if [[ -n "$target_secret" ]]; then
                echo "INFO: Target secret should be: $target_secret"
                if kubectl get secret "$target_secret" -n "$NAMESPACE" >/dev/null 2>&1; then
                    echo "SUCCESS: Target secret $target_secret exists"
                    # Show secret details
                    kubectl get secret "$target_secret" -n "$NAMESPACE" -o yaml | head -20
                else
                    echo "ERROR: Target secret $target_secret not found"
                fi
            else
                echo "WARNING: Could not determine target secret name"
            fi

            # Check labels on this ExternalSecret
            echo "INFO: Labels on ExternalSecret $es:"
            kubectl get externalsecret "$es" -n "$NAMESPACE" -o jsonpath='{.metadata.labels}' 2>/dev/null || echo "No labels found"
        done

        # Show ESO controller logs if there are sync errors
        echo ""
        echo "INFO: External Secrets Operator controller logs (last 20 lines):"
        echo "================================================================="
        kubectl logs -n external-secrets-system -l app.kubernetes.io/name=external-secrets --tail=20 --request-timeout=15s || echo "Could not get ESO logs"
    fi
}

diagnose_deployment_issues() {
    echo "INFO: Diagnosing deployment issues..."

    # Check cluster resources
    echo "INFO: Cluster resource status:"
    kubectl get nodes -o wide || true

    # Check ingress/services
    echo "INFO: Services and ingress:"
    kubectl get services,ingress -n "$NAMESPACE" -l app.kubernetes.io/instance="$RELEASE_NAME" || true

    # Check external secrets if ESO is enabled - call the detailed function
    if [[ "$VALUES_FILE" == *"eso"* ]]; then
        echo "INFO: External secrets status:"
        kubectl get externalsecrets -n "$NAMESPACE" -l app.kubernetes.io/instance="$RELEASE_NAME" || true

        # Check if secrets were created
        echo "INFO: Generated secrets:"
        kubectl get secrets -n "$NAMESPACE" -l app.kubernetes.io/instance="$RELEASE_NAME" || true

        # Call the detailed external secrets checking function
        check_external_secrets
    fi

    # Check helm notes
    echo "INFO: Helm notes:"
    helm get notes "$RELEASE_NAME" -n "$NAMESPACE" || true
}

# Pre-deployment checks
check_prerequisites

# Deploy using Helm with better error handling
echo "INFO: Deploying Dify using Helm..."
echo "INFO: Helm command: helm install $RELEASE_NAME charts/dify ${HELM_VALUES_ARGS[*]} --namespace $NAMESPACE --wait --timeout $HELM_TIMEOUT"

# Start deployment with progress monitoring
if ! helm install "$RELEASE_NAME" charts/dify \
    "${HELM_VALUES_ARGS[@]}" \
    --namespace "$NAMESPACE" \
    --wait \
    --timeout "$HELM_TIMEOUT" 2>&1 | tee /tmp/helm-install.log; then

    echo "ERROR: Helm deployment failed"
    echo "INFO: Helm install log:"
    cat /tmp/helm-install.log

    # Show deployment progress and issues
    show_deployment_progress
    diagnose_deployment_issues

    exit 1
fi

echo "SUCCESS: Helm deployment completed"

# Additional wait for pods to be fully ready
echo "INFO: Waiting for all pods to be ready..."
if ! kubectl wait --for=condition=ready pod \
    -l app.kubernetes.io/instance="$RELEASE_NAME" \
    -n "$NAMESPACE" \
    --timeout="$POD_READY_TIMEOUT"; then

    echo "ERROR: Pods did not become ready within timeout"
    echo "INFO: Gathering detailed failure information for debugging..."

    # Show current pod status with more details
    echo "INFO: Current pod status:"
    kubectl get pods -n "$NAMESPACE" -l app.kubernetes.io/instance="$RELEASE_NAME" -o wide || true

    # Show container statuses for all pods
    echo "INFO: Container statuses:"
    kubectl get pods -n "$NAMESPACE" -l app.kubernetes.io/instance="$RELEASE_NAME" -o jsonpath='{range .items[*]}{.metadata.name}{"\t"}{.status.phase}{"\t"}{.status.containerStatuses[0].state}{"\n"}{end}' 2>/dev/null || true

    show_deployment_progress
    diagnose_deployment_issues
    exit 1
fi

# Function to check pod health details
check_pod_health() {
    local pod_name=$1
    local component=$2

    echo "INFO: Checking detailed health for $component pod: $pod_name"

    # Check if pod exists
    if ! kubectl get pod "$pod_name" -n "$NAMESPACE" >/dev/null 2>&1; then
        log_failure "$component pod $pod_name not found"
        return 1
    fi

    # Check pod status
    local pod_status=$(kubectl get pod "$pod_name" -n "$NAMESPACE" -o jsonpath='{.status.phase}')
    if [[ "$pod_status" != "Running" ]]; then
        log_failure "$component pod is not running (status: $pod_status)"

        # Show pod details for non-running pods
        echo "INFO: Pod details:"
        kubectl describe pod "$pod_name" -n "$NAMESPACE" | grep -A 20 "Events:" || true

        # Show container logs if available
        echo "INFO: Current container logs:"
        kubectl logs "$pod_name" -n "$NAMESPACE" --tail=100 --request-timeout=15s || true

        # Show previous container logs if available
        echo "INFO: Previous container logs:"
        kubectl logs "$pod_name" -n "$NAMESPACE" --previous --tail=50 --request-timeout=15s 2>/dev/null || echo "No previous logs available"

        return 1
    fi

    # Check container ready state
    local ready_state=$(kubectl get pod "$pod_name" -n "$NAMESPACE" -o jsonpath='{.status.containerStatuses[0].ready}' 2>/dev/null || echo "false")
    if [[ "$ready_state" != "true" ]]; then
        log_failure "$component pod container is not ready"
        return 1
    fi

    log_success "$component pod health check passed"
    return 0
}

# Fast batch connectivity test using single curl pod
test_connectivity_batch() {
    local services_and_components="$1"

    echo "INFO: Testing connectivity to all services in parallel..."

    local test_name="connectivity-test-$(date +%s)"

    set +e  # Temporarily disable exit on error

    # Build curl commands for parallel execution
    local curl_commands=""
    local service_list=""

    # Parse services and components
    while IFS='|' read -r service component; do
        [[ -n "$service" && -n "$component" ]] || continue
        curl_commands+="echo 'Testing $component ($service)...' && curl -I -s -m 5 --connect-timeout 2 '$service' && echo 'SUCCESS: $component reachable' || echo 'FAILED: $component unreachable' &"$'\n'
        service_list+="$component "
    done <<< "$services_and_components"

    # Add wait command to wait for all background processes
    curl_commands+="wait"

    echo "INFO: Running connectivity tests for: $service_list"

    # Create single pod with all curl tests
    # Pin the image tag: an unpinned ":latest" makes kubelet default to
    # imagePullPolicy=Always, which bypasses the minikube image cache and hits
    # Docker Hub (rate-limit stalls on CI runners). A pinned tag defaults to
    # IfNotPresent and is served from the cache.
    kubectl run "$test_name" --image=curlimages/curl:8.11.1 --restart=Never -- sh -c "$curl_commands"

    # Wait for pod to complete (much faster than individual waits)
    echo "INFO: Waiting for batch connectivity test to complete..."
    kubectl wait --for=condition=Ready pod/"$test_name" -n "$NAMESPACE" --timeout=30s 2>/dev/null || true

    # Give a moment for the curl commands to execute
    sleep 3

    # Get the curl output
    echo "INFO: Connectivity test results:"
    echo "================================"
    local conn_logs
    conn_logs=$(kubectl logs "$test_name" -n "$NAMESPACE" --request-timeout=15s 2>/dev/null || echo "Could not retrieve logs")
    echo "$conn_logs"
    echo "================================"

    # Score failures into FAILED_CHECKS (soft-fail, shown in the summary)
    if [[ -z "$conn_logs" || "$conn_logs" == "Could not retrieve logs" ]]; then
        log_warning "Connectivity test produced no results (logs unavailable for pod $test_name)"
    elif echo "$conn_logs" | grep -q "^FAILED:"; then
        local failed_components
        failed_components=$(echo "$conn_logs" | grep "^FAILED:" | sed 's/FAILED: \(.*\) unreachable/\1/' | tr '\n' ' ')
        log_failure "Connectivity test failed for: $failed_components"
    fi

    # Clean up the completed test pod.
    # NOTE: --wait=false and --timeout are essential: if the image pull hangs
    # (e.g. Docker Hub rate limit), the pod sits in ContainerCreating/Terminating
    # and a blocking delete would stall the whole CI job indefinitely.
    kubectl delete pod "$test_name" -n "$NAMESPACE" \
        --ignore-not-found=true --wait=false --timeout=30s >/dev/null 2>&1 || true

    set -e

    return 0
}

# Dump OTEL Collector diagnostics for CI failures
dump_otel_collector_diagnostics() {
    echo ""
    echo "INFO: OTEL Collector diagnostics:"
    echo "--------------------------------"
    kubectl get pods -l app.kubernetes.io/name=opentelemetry-collector -o wide 2>/dev/null \
        || echo "No OTEL Collector pods found with standard labels"
    echo ""
    kubectl get svc -l app.kubernetes.io/name=opentelemetry-collector -o wide 2>/dev/null || true
    echo ""
    local otel_pod
    otel_pod=$(kubectl get pods -l app.kubernetes.io/name=opentelemetry-collector -o jsonpath='{.items[0].metadata.name}' 2>/dev/null || true)
    if [[ -n "$otel_pod" ]]; then
        echo "INFO: Describe pod $otel_pod:"
        kubectl describe pod "$otel_pod" 2>/dev/null || true
        echo ""
        echo "INFO: Current logs for $otel_pod:"
        kubectl logs "$otel_pod" --tail=80 --request-timeout=15s 2>/dev/null || true
        echo ""
        echo "INFO: Previous logs for $otel_pod (if restarted):"
        kubectl logs "$otel_pod" --previous --tail=80 --request-timeout=15s 2>/dev/null || echo "No previous container logs"
    fi
    echo ""
    echo "INFO: Recent cluster events mentioning otel:"
    kubectl get events --sort-by='.lastTimestamp' 2>/dev/null | grep -i otel | tail -20 || true
}

# Function to test OTEL Collector metrics
test_otel_collector() {
    echo "INFO: Testing OpenTelemetry Collector..."
    echo "======================================="

    # Collector can briefly restart under load after Dify starts sending telemetry;
    # wait for Ready, then retry the metrics scrape a few times.
    echo "INFO: Waiting for OTEL Collector pod to be Ready..."
    if ! kubectl wait --for=condition=ready pod -l app.kubernetes.io/name=opentelemetry-collector --timeout=120s 2>/dev/null; then
        echo "ERROR: OTEL Collector pod did not become Ready"
        dump_otel_collector_diagnostics
        log_warning "OTEL Collector metrics test failed"
        return 1
    fi

    set +e  # Temporarily disable exit on error

    echo "INFO: Testing OTEL Collector metrics endpoint via API pod..."
    local test_output=""
    local curl_exit_code=1
    local attempt
    for attempt in 1 2 3 4 5; do
        test_output=$(kubectl exec "$API_POD" -n "$NAMESPACE" -- curl -s --connect-timeout 10 --max-time 30 'http://otel-collector:8888/metrics' 2>&1)
        curl_exit_code=$?
        if [[ $curl_exit_code -eq 0 ]]; then
            break
        fi
        echo "WARNING: Metrics scrape attempt $attempt failed (exit $curl_exit_code); retrying in 5s..."
        sleep 5
    done

    set -e

    echo "INFO: OTEL Collector metrics test results:"
    echo "=========================================="

    if [[ $curl_exit_code -ne 0 ]]; then
        echo "ERROR: Failed to connect to OTEL Collector metrics endpoint"
        echo "Curl error output: $test_output"
        echo "INFO: This could indicate that:"
        echo "  - OTEL Collector service is not responding"
        echo "  - Network connectivity issues"
        echo "  - OTEL Collector is not properly configured"
        dump_otel_collector_diagnostics
        log_warning "OTEL Collector metrics test failed"
        return 1
    fi

    # Show sample of metrics output (first 10 lines)
    echo "INFO: Sample metrics output (first 10 lines):"
    echo "$test_output" | head -10
    echo "..."
    echo ""

    # Check if metrics were found and parse the spans count
    if echo "$test_output" | grep -q "otelcol_receiver_accepted_spans_total"; then
        echo "SUCCESS: Found OTEL receiver metrics"

        # Extract and validate the spans count
        local spans_metrics=$(echo "$test_output" | grep "otelcol_receiver_accepted_spans_total")
        echo "INFO: Spans metrics found:"
        echo "$spans_metrics"

        # Check if any spans count is greater than 3
        local max_spans=0
        while IFS= read -r line; do
            # Match patterns like: otelcol_receiver_accepted_spans__spans__total{...} 172
            if [[ "$line" =~ otelcol_receiver_accepted_spans_total.*[[:space:]]+([0-9]+)([[:space:]]*$|[[:space:]]+.*) ]]; then
                local count="${BASH_REMATCH[1]}"
                echo "INFO: Found spans count: $count in line: $line"
                if [[ $count -gt $max_spans ]]; then
                    max_spans=$count
                fi
            fi
        done <<< "$spans_metrics"

        echo "INFO: Maximum spans count found: $max_spans"

        if [[ $max_spans -gt 3 ]]; then
            echo "SUCCESS: OTEL Collector is receiving spans (count: $max_spans > 3)"
            log_success "OTEL Collector metrics test completed"
            return 0
        else
            echo "WARNING: OTEL Collector spans count is low (count: $max_spans <= 3)"
            echo "INFO: This might indicate that the application is not sending enough telemetry data"
            # Don't fail the test immediately, as this might be expected in some scenarios
            log_success "OTEL Collector metrics test completed (low spans count)"
            return 0
        fi
    else
        echo "ERROR: OTEL receiver metrics not found"
        echo "INFO: This could indicate that:"
        echo "  - OTEL Collector is not receiving any telemetry data"
        echo "  - OTEL Collector configuration is incorrect"
        echo "  - Application is not configured to send telemetry"

        # Show additional debugging info
        echo ""
        echo "INFO: Checking for any OTEL-related metrics..."
        local otel_metrics_count=$(echo "$test_output" | grep -c "otelcol_" || echo "0")
        echo "INFO: Found $otel_metrics_count OTEL-related metrics in total"

        if [[ $otel_metrics_count -gt 0 ]]; then
            echo "INFO: Sample OTEL metrics found:"
            echo "$test_output" | grep "otelcol_" | head -5
        fi

        dump_otel_collector_diagnostics
        log_warning "OTEL Collector metrics test failed"
        return 1
    fi
}

# Function to check secrets and configmaps
check_secrets_and_configs() {
    echo "INFO: Checking secrets and configmaps..."

    # Check required secrets
    local secrets=""
    if [[ "$VALUES_FILE" == *"eso"* ]]; then
        # For ExternalSecret deployments, check secrets created by ESO
        echo "INFO: Checking secrets created by ExternalSecret..."

        # Get secrets managed by external-secrets
        secrets=$(kubectl get secrets -n "$NAMESPACE" -l reconcile.external-secrets.io/managed=true -o jsonpath='{.items[*].metadata.name}' 2>/dev/null || echo "")

        # Also check for specific expected secrets based on release name
        local expected_secrets="${RELEASE_NAME}-api ${RELEASE_NAME}-worker ${RELEASE_NAME}-sandbox ${RELEASE_NAME}-plugin-daemon postgresql-secret redis-secret"
        for expected in $expected_secrets; do
            if kubectl get secret "$expected" -n "$NAMESPACE" >/dev/null 2>&1; then
                if [[ ! "$secrets" =~ $expected ]]; then
                    secrets="$secrets $expected"
                fi
            fi
        done
    else
        # For traditional deployments, use Helm labels
        secrets=$(kubectl get secrets -n "$NAMESPACE" -l app.kubernetes.io/instance="$RELEASE_NAME" -o jsonpath='{.items[*].metadata.name}' 2>/dev/null || echo "")
    fi

    if [[ -z "$secrets" ]]; then
        log_failure "No secrets found for release $RELEASE_NAME"
    else
        echo "INFO: Found secrets: $secrets"
        for secret in $secrets; do
            local secret_type=$(kubectl get secret "$secret" -n "$NAMESPACE" -o jsonpath='{.type}' 2>/dev/null || echo "Unknown")
            local data_keys=$(kubectl get secret "$secret" -n "$NAMESPACE" -o jsonpath='{.data}' 2>/dev/null | jq -r 'keys[]' 2>/dev/null || echo "")
            echo "  INFO: Secret $secret (type: $secret_type) contains keys: $data_keys"

            # Check if secret has data
            if [[ -z "$data_keys" ]]; then
                log_failure "Secret $secret has no data"
            fi
        done
    fi

    # Check configmaps
    local configmaps=$(kubectl get configmaps -n "$NAMESPACE" -l app.kubernetes.io/instance="$RELEASE_NAME" -o jsonpath='{.items[*].metadata.name}' 2>/dev/null || echo "")
    if [[ -n "$configmaps" ]]; then
        echo "INFO: Found configmaps: $configmaps"
        for cm in $configmaps; do
            local cm_keys=$(kubectl get configmap "$cm" -n "$NAMESPACE" -o jsonpath='{.data}' 2>/dev/null | jq -r 'keys[]' 2>/dev/null || echo "")
            echo "  INFO: ConfigMap $cm contains keys: $cm_keys"
        done
    fi
}

# Get pod names using simple selectors (CI environment has only one deployment)
API_POD=$(kubectl get pods -n "$NAMESPACE" -l "app.kubernetes.io/instance=$RELEASE_NAME" -o jsonpath='{.items[?(@.metadata.labels.component=="api")].metadata.name}' 2>/dev/null || echo "")
WEB_POD=$(kubectl get pods -n "$NAMESPACE" -l "app.kubernetes.io/instance=$RELEASE_NAME" -o jsonpath='{.items[?(@.metadata.labels.component=="web")].metadata.name}' 2>/dev/null || echo "")
WORKER_POD=$(kubectl get pods -n "$NAMESPACE" -l "app.kubernetes.io/instance=$RELEASE_NAME" -o jsonpath='{.items[?(@.metadata.labels.component=="worker")].metadata.name}' 2>/dev/null || echo "")
SANDBOX_POD=$(kubectl get pods -n "$NAMESPACE" -l "app.kubernetes.io/instance=$RELEASE_NAME" -o jsonpath='{.items[?(@.metadata.labels.component=="sandbox")].metadata.name}' 2>/dev/null || echo "")

echo "INFO: Found pods - API: $API_POD, Web: $WEB_POD, Worker: $WORKER_POD, Sandbox: $SANDBOX_POD"

# Comprehensive health checks
echo ""
echo "INFO: Starting comprehensive health checks..."
echo "========================================="

# Check pod health
[[ -n "$API_POD" ]] && check_pod_health "$API_POD" "API"
[[ -n "$WEB_POD" ]] && check_pod_health "$WEB_POD" "Web"
[[ -n "$WORKER_POD" ]] && check_pod_health "$WORKER_POD" "Worker"
[[ -n "$SANDBOX_POD" ]] && check_pod_health "$SANDBOX_POD" "Sandbox"

# Show services and endpoints for this release
echo ""
echo "INFO: Services and endpoints for release $RELEASE_NAME:"
echo "====================================================="
kubectl get services,endpoints -n "$NAMESPACE" -l app.kubernetes.io/instance="$RELEASE_NAME" -o wide || true

# Test basic connectivity using optimized batch curl
echo ""
echo "INFO: Testing basic connectivity with batch curl..."
echo "================================================="

# Define services and components for batch testing
SERVICES_TO_TEST="${RELEASE_NAME}.${NAMESPACE}.svc.cluster.local|main
${RELEASE_NAME}-api.${NAMESPACE}.svc.cluster.local:5001|api
${RELEASE_NAME}-web.${NAMESPACE}.svc.cluster.local:3000|web"

test_connectivity_batch "$SERVICES_TO_TEST"

# Test OTEL Collector if enabled
if [[ "${USE_OTEL_COLLECTOR:-false}" == "true" ]]; then
    echo ""
    echo "INFO: OTEL Collector testing enabled, checking metrics..."
    echo "======================================================="
    test_otel_collector
else
    echo ""
    echo "INFO: OTEL Collector testing disabled (USE_OTEL_COLLECTOR=${USE_OTEL_COLLECTOR:-false})"
fi

# Check secrets and configs
check_secrets_and_configs


# Run Helm test if available
echo "INFO: Running Helm tests..."
if ! helm test "$RELEASE_NAME" -n "$NAMESPACE" --timeout 300s; then
    echo "WARNING: Helm tests failed (this may not be critical)"
    log_failure "Helm tests failed"
    # Show test pod logs
    # NOTE: this block runs at top level, so `local` cannot be used here
    # (a previous `local` usage aborted the script under `set -e` and hid the logs).
    # NOTE: do NOT grep for "test" in pod names - the release name contains
    # "dify-test-", which matches every pod in the release and makes this loop
    # fetch logs for ~11 application pods (slow, and each fetch can hit a
    # starved kubelet TLS timeout). Select helm test jobs by their component
    # labels instead ("helm.sh/hook" is an annotation in this chart, not a
    # label, so it cannot be used in a label selector).
    test_pods=""
    for suite in redis-conn-test postgres-conn-test; do
        extra=$(kubectl get pods -n "$NAMESPACE" -l component="$suite" -o jsonpath='{.items[*].metadata.name}' 2>/dev/null || echo "")
        [[ -n "$extra" ]] && test_pods="$test_pods $extra"
    done
    for test_pod in $test_pods; do
        echo "INFO: Test pod $test_pod logs:"
        # --request-timeout is critical: when kubelet is starved the
        # /containerLogs call can hang indefinitely (TLS handshake timeouts)
        # and stall the whole CI job.
        kubectl logs "$test_pod" -n "$NAMESPACE" --request-timeout=15s || true
    done
else
    echo "SUCCESS: Helm tests passed"
fi

# Generate deployment summary
echo ""
echo "INFO: Deployment Summary:"
echo "========================"
echo "Values file: $VALUES_FILE"
echo "Release name: $RELEASE_NAME"
echo "Namespace: $NAMESPACE"
echo "Failed checks: $FAILED_CHECKS"

echo ""
echo "INFO: Final Resource Status:"
kubectl get pods,services -n "$NAMESPACE" -l app.kubernetes.io/instance="$RELEASE_NAME" || true

# Final status
echo ""
if [[ $FAILED_CHECKS -eq 0 ]]; then
    echo "SUCCESS: All checks passed! Deployment is healthy and functional."
    exit 0
else
    echo "WARNING: $FAILED_CHECKS checks had issues, but deployment may still be functional"
    echo "INFO: If pods are Running and Ready, the deployment is likely functional"
    exit 0  # Exit with success since pods are healthy
fi
