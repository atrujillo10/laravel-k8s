{{- define "laravel.labels" -}}
app.kubernetes.io/name: laravel-app
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version }}
{{- end }}

{{- define "laravel.selectorLabels" -}}
app: laravel-app
{{- end }}
