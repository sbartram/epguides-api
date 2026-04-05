{{/*
Expand the name of the chart.
*/}}
{{- define "epguides.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create a default fully qualified app name.
*/}}
{{- define "epguides.fullname" -}}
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
Common labels
*/}}
{{- define "epguides.labels" -}}
helm.sh/chart: {{ include "epguides.name" . }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{/*
App selector labels
*/}}
{{- define "epguides.appSelectorLabels" -}}
app.kubernetes.io/name: {{ include "epguides.fullname" . }}
app.kubernetes.io/component: app
{{- end }}

{{/*
Redis selector labels
*/}}
{{- define "epguides.redisSelectorLabels" -}}
app.kubernetes.io/name: {{ include "epguides.fullname" . }}
app.kubernetes.io/component: redis
{{- end }}
