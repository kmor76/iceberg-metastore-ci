{{/*
Standard name helpers (helm create style).
*/}}
{{- define "iceberg-metastore.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "iceberg-metastore.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "iceberg-metastore.fullname" -}}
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

{{- define "iceberg-metastore.serviceAccountName" -}}
{{- if .Values.serviceAccount.create -}}
{{- default (include "iceberg-metastore.fullname" .) .Values.serviceAccount.name | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- default "default" .Values.serviceAccount.name -}}
{{- end -}}
{{- end }}

{{/*
Labels shared across resources.
*/}}
{{- define "iceberg-metastore.labels" -}}
helm.sh/chart: {{ include "iceberg-metastore.chart" . }}
{{ include "iceberg-metastore.selectorLabels" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{- define "iceberg-metastore.selectorLabels" -}}
app.kubernetes.io/name: {{ include "iceberg-metastore.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{/*
Compute the name of the credentials Secret.
*/}}
{{- define "iceberg-metastore.credentialsSecret" -}}
{{- default (printf "%s-credentials" (include "iceberg-metastore.fullname" .)) .Values.catalog.credentialsSecret | trunc 63 | trimSuffix "-" -}}
{{- end }}

{{/*
Postgres service name (bundled) — used as JDBC host and as the StatefulSet serviceName.
*/}}
{{- define "iceberg-metastore.postgres.fullname" -}}
{{- printf "%s-postgres" (include "iceberg-metastore.fullname" .) | trunc 63 | trimSuffix "-" -}}
{{- end }}

{{/*
JDBC host for the catalog: bundled postgres service, or external host.
*/}}
{{- define "iceberg-metastore.jdbcHost" -}}
{{- if .Values.postgres.enabled -}}
{{- include "iceberg-metastore.postgres.fullname" . -}}
{{- else if .Values.postgres.external.host -}}
{{- .Values.postgres.external.host -}}
{{- else -}}
{{- fail "postgres.enabled=false: set postgres.external.host" -}}
{{- end -}}
{{- end }}

{{/*
S3 endpoint for the catalog (external S3 is required — MinIO is not bundled).
*/}}
{{- define "iceberg-metastore.s3Endpoint" -}}
{{- if .Values.catalog.s3.endpoint -}}
{{- .Values.catalog.s3.endpoint -}}
{{- else -}}
{{- fail "outer S3: set catalog.s3.endpoint" -}}
{{- end -}}
{{- end }}

{{/*
Warehouse location (external S3 — user-provided, required).
*/}}
{{- define "iceberg-metastore.warehouse" -}}
{{- if .Values.catalog.warehouse -}}
{{- .Values.catalog.warehouse -}}
{{- else -}}
{{- fail "outer S3: set catalog.warehouse" -}}
{{- end -}}
{{- end }}