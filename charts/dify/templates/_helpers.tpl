{{/*
Expand the name of the chart.
*/}}
{{- define "dify.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create a default fully qualified app name.
We truncate at 63 chars because some Kubernetes name fields are limited to this (by the DNS naming spec).
If release name contains chart name it will be used as a full name.
*/}}
{{- define "dify.fullname" -}}
{{- if .Values.fullnameOverride }}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- $name := default .Chart.Name .Values.nameOverride }}
{{- if contains $name .Release.Name }}
{{- .Release.Name | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Create a default fully qualified api name.
We truncate at 63 chars because some Kubernetes name fields are limited to this (by the DNS naming spec).
*/}}
{{- define "dify.api.fullname" -}}
{{ template "dify.fullname" . }}-api
{{- end -}}

{{/*
Create a default fully qualified worker name.
We truncate at 63 chars because some Kubernetes name fields are limited to this (by the DNS naming spec).
*/}}
{{- define "dify.worker.fullname" -}}
{{ template "dify.fullname" . }}-worker
{{- end -}}

{{/*
Create a default fully qualified external agents name.
We truncate at 63 chars because some Kubernetes name fields are limited to this (by the DNS naming spec).
*/}}
{{- define "dify.workerExternalAgents.fullname" -}}
{{ template "dify.fullname" . }}-external-agents
{{- end -}}

{{/*
Create a default fully qualified celery beat name.
We truncate at 63 chars because some Kubernetes name fields are limited to this (by the DNS naming spec).
*/}}
{{- define "dify.beat.fullname" -}}
{{ template "dify.fullname" . }}-beat
{{- end -}}

{{/*
Create a default fully qualified api-websocket name.
We truncate at 63 chars because some Kubernetes name fields are limited to this (by the DNS naming spec).
*/}}
{{- define "dify.apiWebsocket.fullname" -}}
{{ template "dify.fullname" . }}-api-websocket
{{- end -}}

{{/*
Create a default fully qualified web name.
We truncate at 63 chars because some Kubernetes name fields are limited to this (by the DNS naming spec).
*/}}
{{- define "dify.web.fullname" -}}
{{ template "dify.fullname" . }}-web
{{- end -}}

{{/*
Create a default fully qualified web name.
We truncate at 63 chars because some Kubernetes name fields are limited to this (by the DNS naming spec).
*/}}
{{- define "dify.sandbox.fullname" -}}
{{ template "dify.fullname" . }}-sandbox
{{- end -}}

{{/*
Create a default fully qualified ssrf-proxy name.
We truncate at 63 chars because some Kubernetes name fields are limited to this (by the DNS naming spec).
*/}}
{{- define "dify.ssrfProxy.fullname" -}}
{{ template "dify.fullname" . }}-ssrf-proxy
{{- end -}}

{{/*
Create a default fully qualified nginx name.
We truncate at 63 chars because some Kubernetes name fields are limited to this (by the DNS naming spec).
*/}}
{{- define "dify.nginx.fullname" -}}
{{ template "dify.fullname" . }}-proxy
{{- end -}}

{{/*
Create a default fully qualified plugin-daemon name.
We truncate at 63 chars because some Kubernetes name fields are limited to this (by the DNS naming spec).
*/}}
{{- define "dify.pluginDaemon.fullname" -}}
{{ template "dify.fullname" . }}-plugin-daemon
{{- end -}}

{{/*
Create a default fully qualified agent-backend name.
We truncate at 63 chars because some Kubernetes name fields are limited to this (by the DNS naming spec).
*/}}
{{- define "dify.agentBackend.fullname" -}}
{{ template "dify.fullname" . }}-agent-backend
{{- end -}}

{{/*
Create a default fully qualified local-sandbox name.
We truncate at 63 chars because some Kubernetes name fields are limited to this (by the DNS naming spec).
*/}}
{{- define "dify.localSandbox.fullname" -}}
{{ template "dify.fullname" . }}-local-sandbox
{{- end -}}

{{/*
Create a default fully qualified agent-ssrf-proxy name.
We truncate at 63 chars because some Kubernetes name fields are limited to this (by the DNS naming spec).
*/}}
{{- define "dify.agentSsrfProxy.fullname" -}}
{{ template "dify.fullname" . }}-agent-ssrf-proxy
{{- end -}}

{{/*
Create chart name and version as used by the chart label.
*/}}
{{- define "dify.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Common labels
*/}}
{{- define "dify.labels" -}}
helm.sh/chart: {{ include "dify.chart" . }}
{{ include "dify.selectorLabels" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{/* labels defiend by user*/}}
{{- define "dify.ud.labels" -}}
{{- if .Values.labels }}
{{- toYaml .Values.labels }}
{{- end -}}
{{- end -}}

{{/* annotations defiend by user*/}}
{{- define "dify.ud.annotations" -}}
{{- if .Values.annotations }}
{{- toYaml .Values.annotations }}
{{- end -}}
{{- end -}}

{{/*
Selector labels
*/}}
{{- define "dify.selectorLabels" -}}
app.kubernetes.io/name: {{ include "dify.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{/*
Create the name of the service account to use for the Dify API
*/}}
{{- define "dify.api.serviceAccountName" -}}
{{- if .Values.api.serviceAccount.create -}}
    {{ default (include "dify.api.fullname" .) .Values.api.serviceAccount.name | trunc 63 | trimSuffix "-" }}
{{- else -}}
    {{ default "default" .Values.api.serviceAccount.name }}
{{- end -}}
{{- end -}}

{{/*
Create the name of the service account to use for the Proxy
*/}}
{{- define "dify.proxy.serviceAccountName" -}}
{{- if .Values.proxy.serviceAccount.create -}}
    {{ default (include "dify.nginx.fullname" .) .Values.proxy.serviceAccount.name | trunc 63 | trimSuffix "-" }}
{{- else -}}
    {{ default "default" .Values.proxy.serviceAccount.name }}
{{- end -}}
{{- end -}}

{{/*
Create the name of the service account to use for the Sandbox
*/}}
{{- define "dify.sandbox.serviceAccountName" -}}
{{- if .Values.sandbox.serviceAccount.create -}}
    {{ default (include "dify.sandbox.fullname" .) .Values.sandbox.serviceAccount.name | trunc 63 | trimSuffix "-" }}
{{- else -}}
    {{ default "default" .Values.sandbox.serviceAccount.name }}
{{- end -}}
{{- end -}}

{{/*
Create the name of the service account to use for the ssrfProxy
*/}}
{{- define "dify.ssrfProxy.serviceAccountName" -}}
{{- if .Values.ssrfProxy.serviceAccount.create -}}
    {{ default (include "dify.ssrfProxy.fullname" .) .Values.ssrfProxy.serviceAccount.name | trunc 63 | trimSuffix "-" }}
{{- else -}}
    {{ default "default" .Values.ssrfProxy.serviceAccount.name }}
{{- end -}}
{{- end -}}

{{/*
Create the name of the service account to use for the Web
*/}}
{{- define "dify.web.serviceAccountName" -}}
{{- if .Values.web.serviceAccount.create -}}
    {{ default (include "dify.web.fullname" .) .Values.web.serviceAccount.name | trunc 63 | trimSuffix "-" }}
{{- else -}}
    {{ default "default" .Values.web.serviceAccount.name }}
{{- end -}}
{{- end -}}

{{/*
Create the name of the service account to use for the Dify Worker
*/}}
{{- define "dify.worker.serviceAccountName" -}}
{{- if .Values.worker.serviceAccount.create -}}
    {{ default (include "dify.worker.fullname" .) .Values.worker.serviceAccount.name | trunc 63 | trimSuffix "-" }}
{{- else -}}
    {{ default "default" .Values.worker.serviceAccount.name }}
{{- end -}}
{{- end -}}

{{/*
Create the name of the service account to use for the Dify External Agents
*/}}
{{- define "dify.workerExternalAgents.serviceAccountName" -}}
{{- if .Values.workerExternalAgents.serviceAccount.create -}}
    {{ default (include "dify.workerExternalAgents.fullname" .) .Values.workerExternalAgents.serviceAccount.name | trunc 63 | trimSuffix "-" }}
{{- else -}}
    {{ default "default" .Values.workerExternalAgents.serviceAccount.name }}
{{- end -}}
{{- end -}}

{{/*
Create the name of the service account to use for the celery beat
*/}}
{{- define "dify.beat.serviceAccountName" -}}
{{- if .Values.beat.serviceAccount.create -}}
    {{ default (include "dify.beat.fullname" .) .Values.beat.serviceAccount.name | trunc 63 | trimSuffix "-" }}
{{- else -}}
    {{ default "default" .Values.beat.serviceAccount.name }}
{{- end -}}
{{- end -}}

{{/*
Create the name of the service account to use for the api-websocket pod
*/}}
{{- define "dify.apiWebsocket.serviceAccountName" -}}
{{- if .Values.apiWebsocket.serviceAccount.create -}}
    {{ default (include "dify.apiWebsocket.fullname" .) .Values.apiWebsocket.serviceAccount.name | trunc 63 | trimSuffix "-" }}
{{- else -}}
    {{ default "default" .Values.apiWebsocket.serviceAccount.name }}
{{- end -}}
{{- end -}}

{{/*
Create the name of the service account to use for the Dify Plugin Daemon
*/}}
{{- define "dify.pluginDaemon.serviceAccountName" -}}
{{- if .Values.pluginDaemon.serviceAccount.create -}}
    {{ default (include "dify.pluginDaemon.fullname" .) .Values.pluginDaemon.serviceAccount.name | trunc 63 | trimSuffix "-" }}
{{- else -}}
    {{ default "default" .Values.pluginDaemon.serviceAccount.name }}
{{- end -}}
{{- end -}}

{{/*
Create the name of the service account to use for the Agent Backend
*/}}
{{- define "dify.agentBackend.serviceAccountName" -}}
{{- if .Values.agentBackend.serviceAccount.create -}}
    {{ default (include "dify.agentBackend.fullname" .) .Values.agentBackend.serviceAccount.name | trunc 63 | trimSuffix "-" }}
{{- else -}}
    {{ default "default" .Values.agentBackend.serviceAccount.name }}
{{- end -}}
{{- end -}}

{{/*
Create the name of the service account to use for the Local Sandbox
*/}}
{{- define "dify.localSandbox.serviceAccountName" -}}
{{- if .Values.localSandbox.serviceAccount.create -}}
    {{ default (include "dify.localSandbox.fullname" .) .Values.localSandbox.serviceAccount.name | trunc 63 | trimSuffix "-" }}
{{- else -}}
    {{ default "default" .Values.localSandbox.serviceAccount.name }}
{{- end -}}
{{- end -}}

{{/*
Create the name of the service account to use for the agentSsrfProxy
*/}}
{{- define "dify.agentSsrfProxy.serviceAccountName" -}}
{{- if .Values.agentSsrfProxy.serviceAccount.create -}}
    {{ default (include "dify.agentSsrfProxy.fullname" .) .Values.agentSsrfProxy.serviceAccount.name | trunc 63 | trimSuffix "-" }}
{{- else -}}
    {{ default "default" .Values.agentSsrfProxy.serviceAccount.name }}
{{- end -}}
{{- end -}}

{{/*
Create the Redis fullname following the same logic as the Redis subchart's common.names.fullname.
This matches the naming convention used by the Bitnami Redis chart.
Note: This helper should only be called when redis.enabled is true.
*/}}
{{- define "dify.redis.fullname" -}}
{{- if and .Values.redis .Values.redis.fullnameOverride -}}
{{- .Values.redis.fullnameOverride | trunc 63 | trimSuffix "-" -}}
{{- else if .Values.redis -}}
{{- $name := default "redis" .Values.redis.nameOverride -}}
{{- if contains $name .Release.Name -}}
{{- .Release.Name | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" -}}
{{- end -}}
{{- else -}}
{{- printf "%s-redis" .Release.Name | trunc 63 | trimSuffix "-" -}}
{{- end -}}
{{- end -}}

{{/*
Create the PostgreSQL fullname following the same logic as the PostgreSQL subchart's common.names.fullname.
This matches the naming convention used by the Bitnami PostgreSQL chart.
Note: This helper should only be called when postgresql.enabled is true.
*/}}
{{- define "dify.postgresql.fullname" -}}
{{- if and .Values.postgresql .Values.postgresql.fullnameOverride }}
    {{- .Values.postgresql.fullnameOverride | trunc 63 | trimSuffix "-" -}}
{{- else if .Values.postgresql }}
    {{- $name := default "postgresql" .Values.postgresql.nameOverride -}}
    {{- if contains $name .Release.Name }}
        {{- .Release.Name | trunc 63 | trimSuffix "-" -}}
    {{- else }}
        {{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" -}}
    {{- end -}}
{{- else }}
    {{- printf "%s-postgresql" .Release.Name | trunc 63 | trimSuffix "-" -}}
{{- end -}}
{{- end -}}

{{/*
Create the PostgreSQL primary fullname following the same logic as the PostgreSQL subchart's postgresql.primary.fullname.
This matches the service name used by the Bitnami PostgreSQL chart for the primary database service.
Note: This helper should only be called when postgresql.enabled is true.
*/}}
{{- define "dify.postgresql.primary.fullname" -}}
{{- if eq .Values.postgresql.architecture "replication" }}
    {{- $fullname := include "dify.postgresql.fullname" . -}}
    {{- $primaryName := default "primary" .Values.postgresql.primary.name -}}
    {{- printf "%s-%s" $fullname $primaryName | trunc 63 | trimSuffix "-" -}}
{{- else -}}
    {{- include "dify.postgresql.fullname" . -}}
{{- end -}}
{{- end -}}
