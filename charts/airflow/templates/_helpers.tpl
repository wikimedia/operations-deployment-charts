
{{/*
    copy of the app.generic.container template, with support for fetching
    PG connection details from the PG secrets
*/}}
{{- define "app.airflow.container" }}
# The main application container
- name: {{ template "base.name.release" . }}
  image: {{ template "app.generic._image" . }}
  imagePullPolicy: {{ .Values.docker.pull_policy }}
  {{- include "app.generic._command" . | indent 2 }}
  ports:
    - containerPort: {{ .Values.app.port }}
  {{- if .Values.debug.enabled }}
  {{- range .Values.debug.ports }}
    - containerPort: {{ . }}
  {{- end }}{{ end }}
  {{- with .Values.app.liveness_probe }}
  livenessProbe:
  {{- toYaml . | nindent 4 }}
  {{- end }}
  {{- with .Values.app.readiness_probe }}
  readinessProbe:
  {{- toYaml . | nindent 4 }}
  {{- end }}
  {{- include "app.airflow.env" . | indent 2 }}
  {{- include "base.helper.resources" .Values.app | indent 2 }}
  {{- include "base.helper.restrictedSecurityContext" . | indent 2 }}
  volumeMounts:
  {{- include "app.airflow.volumeMounts" . | indent 2 }}
  {{- include "kerberos.volumeMounts" (dict "Root" . "profiles" (list "keytab")) | indent 2 }}
{{- end }}

{{- define "app.airflow.scheduler" }}
- name: {{ template "base.name.release" .Root }}
  image: {{ template "app.generic._image" .Root }}
  imagePullPolicy: {{ .Root.Values.docker.pull_policy }}
  command: ["airflow"]
  args: ["scheduler", "--pid" , "/tmp/airflow-scheduler.pid"]
  ports:
  {{- if has "LocalExecutor" .profiles }}
  - containerPort: {{ .Root.Values.scheduler.local_executor_api_port }}
  {{- end }}
  - containerPort: {{ .Root.Values.config.airflow.config.scheduler.scheduler_health_check_server_port }}
  {{- with .Root.Values.scheduler.liveness_probe }}
  livenessProbe:
  {{- toYaml . | nindent 4 }}
  {{- end }}
  {{- with .Root.Values.scheduler.readiness_probe }}
  readinessProbe:
  {{- toYaml . | nindent 4 }}
  {{- end }}
  {{- include "app.airflow.env" .Root | indent 2 }}
  {{- if has "LocalExecutor" .profiles }}
  {{- include "app.airflow.env.hadoop" .Root | indent 2 }}
  {{- end }}
  {{- include "base.helper.resources" .Root.Values.scheduler | indent 2 }}
  {{- include "base.helper.restrictedSecurityContext" .Root | indent 2 }}
  volumeMounts:
  {{- include "app.airflow.volumeMounts" .Root | indent 2 }}
  {{- include "kerberos.volumeMounts" (dict "Root" .Root) | indent 2 }}
  {{- if has "LocalExecutor" .profiles }}
  {{- include "app.worker.volumeMounts.hadoop" .Root | indent 2 }}
  {{- end }}
{{- end }}

{{- define "app.airflow.triggerer" }}
- name: {{ template "base.name.release" $ }}
  image: {{ template "app.generic._image" $ }}
  imagePullPolicy: {{ $.Values.docker.pull_policy }}
  command: ["airflow"]
  args: ["triggerer", "--pid" , "/tmp/airflow-triggerer.pid"]
  ports:
  - containerPort: {{ $.Values.triggerer.port }}
  {{- with $.Values.triggerer.liveness_probe }}
  livenessProbe:
  {{- toYaml $.Values.triggerer.liveness_probe | nindent 4 }}
  {{- end }}
  {{- with $.Values.triggerer.readiness_probe }}
  readinessProbe:
  {{- toYaml $.Values.triggerer.readiness_probe | nindent 4 }}
  {{- end }}
  {{- include "app.airflow.env" $ | indent 2 }}
  {{- include "base.helper.resources" $.Values.triggerer | indent 2 }}
  {{- include "base.helper.restrictedSecurityContext" $ | indent 2 }}
  volumeMounts:
  {{- include "app.airflow.volumeMounts" $ | indent 2 }}
{{- end }}

{{- define "app.airflow.dag-processor" }}
- name: {{ template "base.name.release" $ }}
  image: {{ template "app.generic._image" $ }}
  imagePullPolicy: {{ $.Values.docker.pull_policy }}
  command: ["airflow"]
  args: ["dag-processor", "--pid" , "/tmp/airflow-dag-processor.pid"]
  {{- with $.Values.dagProcessor.liveness_probe }}
  livenessProbe:
  {{- toYaml $.Values.dagProcessor.liveness_probe | nindent 4 }}
  {{- end }}
  {{- include "app.airflow.env" $ | indent 2 }}
  {{- include "base.helper.resources" $.Values.dagProcessor | indent 2 }}
  {{- include "base.helper.restrictedSecurityContext" $ | indent 2 }}
  volumeMounts:
  {{- include "app.airflow.volumeMounts" $ | indent 2 }}
{{- end }}

{{- define "app.airflow.wait-for-initdb" }}
{{- if $.Values.app.waitForMigrations }}
initContainers:
- name: {{ template "base.name.release" $ }}-wait-for-initdb
  image: {{ template "app.generic._image" $ }}
  imagePullPolicy: {{ $.Values.docker.pull_policy }}
  command: ["airflow"]
  args:
  - db
  - check-migrations
  - --migration-wait-timeout=60
  {{- include "app.airflow.env" $ | indent 2 }}
  {{- include "base.helper.resources" $.Values.app | indent 2 }}
  {{- include "base.helper.restrictedSecurityContext" $ | indent 2 }}
  volumeMounts:
  {{- include "app.airflow.volumeMounts" $ | indent 2 }}
{{- end }}
{{- end }}

{{- define "app.airflow.env" }}
{{- $krbPrincipal := include "evalValue" (dict "value" $.Values.config.airflow.config.kerberos.principal "Root" $) }}
env:
- name: SERVICE_IDENTIFIER
  value: {{ template "base.name.release" . }}
{{- range $k, $v := .Values.config.public }}
- name: {{ $k | upper }}
  value: {{ $v | quote }}
{{- end }}
{{- range $k, $v := .Values.config.private }}
- name: {{ $k | upper }}
  valueFrom:
    secretKeyRef:
      name: {{ template "base.name.release" $ }}-secret-config
      key: {{ $k }}
{{- end }}
{{- range $secret_data_name, $env_var := .Values.postgresql.secrets }}
- name: {{ $env_var }}
  valueFrom:
    secretKeyRef:
      name: {{ $.Values.pgServiceName }}-app
      key: {{ $secret_data_name }}
{{- end }}
- name: POOLER_NAME
  value: {{ $.Values.pgServiceName }}-pooler-rw
{{- /*
  According to https://github.com/sqlalchemy/sqlalchemy/discussions/8386, when using pgbouncer and sqlalchemy,
  we should delegate all pooling to pgbouncer, and disable it at the sqlalchemy level.
  This is done by setting `poolclass=NullPool` at the sqlalchemy level, which airflow does when you pass
  AIRFLOW__DATABASE__SQL_ALCHEMY_POOL_ENABLED = False.
  cf https://github.com/apache/airflow/blob/9af26368df3651b21c66ccefa6147158ecf2a8d7/airflow/settings.py#L523-L525
*/}}
- name: AIRFLOW__DATABASE__SQL_ALCHEMY_POOL_ENABLED
  value: "False"
- name: AIRFLOW_INSTANCE_NAME
  value: {{ $.Values.config.airflow.instance_name }}
- name: AIRFLOW_ENVIRONMENT_NAME
{{- if $.Values.devenv.enabled }}
  value: dev_wmf
{{- else }}
  value: wmf
{{- end }}
- name: AIRFLOW_SCHEDULER_HOSTNAME
{{- if $.Values.scheduler.enabled }}
  value: {{ $.Values.scheduler.service_name }}
{{- else }}
  value: {{ $.Values.scheduler.remote_host }}
{{- end }}
{{- if $.Values.kerberos.enabled }}
{{- include "app.airflow.env.kerberos" (dict "Root" .) }}
{{- if $.Values.devenv.enabled }}
- name: AIRFLOW_APPOWNER
  value: {{ index (splitList "@" $krbPrincipal) 0 }}
{{- else }}
- name: AIRFLOW_APPOWNER
  value: {{ index (splitList "/" $krbPrincipal) 0 }}
- name: AIRFLOW_KERBEROS_HOSTNAME
  value: {{ index (splitList "/" $krbPrincipal) 1 }}
{{- end }}
- name: KRB5_PRINCIPAL
  value: {{ $krbPrincipal }}
{{- end }}
{{- include "airflow.env.requests-ca-bundle" . }}
{{- include "airflow.env.s3" . }}
- name: SCARF_ANALYTICS
  value: "False"
- name: ENVOY_SERVICE_NAME
  value: {{ template "service.envoy" . }}
- name: AIRFLOW_API_URL
  value: "{{ include "evalValue" (dict "value" $.Values._vars.airflow_api_url "Root" $) }}"
{{- with $.Values.config.airflow.auth.service_token }}
{{- if and .audience .path }}
- name: AIRFLOW_SERVICE_TOKEN
  value: "{{ $.Values._vars.airflow_service_token_dir }}/{{ .path }}"
{{- end }}
{{- end }}
{{- end }}

{{- define "airflow.env.requests-ca-bundle" }}
- name: REQUESTS_CA_BUNDLE
  value: /etc/ssl/certs/ca-certificates.crt
{{- end }}

{{- define "airflow.env.s3" }}
{{- /*
  We disable checksum calculation introduced in boto 1.36, as it only pertains to AWS S3, not our Ceph implementation
  cf https://docs.aws.amazon.com/sdkref/latest/guide/feature-dataintegrity.html
*/}}
- name: AWS_REQUEST_CHECKSUM_CALCULATION
  value: WHEN_REQUIRED
- name: AWS_RESPONSE_CHECKSUM_VALIDATION
  value: WHEN_REQUIRED
{{- end }}

{{/* Represents a Go variable as an INI value */}}
{{- define "toIniValue" -}}
{{- if kindIs "bool" .value -}}
{{- .value | toString | camelcase }}
{{- else -}}
{{ .value }}
{{- end -}}
{{- end -}}

{{/* Represents a Go variable as a literal Python value */}}
{{- define "toPythonValue" -}}
{{- if eq (toYaml .value) "null" -}}
None
{{- else if kindIs "string" .value -}}
{{- .value | quote }}
{{- else if kindIs "float64" .value -}}
{{- .value }}
{{- else if kindIs "int64" .value -}}
{{- .value }}
{{- else if kindIs "bool" .value -}}
{{- .value | toString | camelcase }}
{{- else if kindIs "slice" .value -}}
[{{- range $i, $item := .value -}}{{- template "toPythonValue" (dict "value" $item) -}}{{- if lt  $i (sub (len $.value) 1) }}, {{- else -}}]{{- end -}}{{- end -}}
{{- else if kindIs "map" .value -}}
{ {{- range $key, $val := .value }}{{ $key | quote }}: {{ template "toPythonValue" (dict "value" $val) }},{{- end -}} }
{{- end -}}
{{- end -}}
{{- /*
  Recursively evaluate a value until it is no longer if the form of a helm template.
  We need this template to be recursive because we could have a setup of the following form

  x: "hi"
  y: "{{ $.Values.x }}"
  z: "{{ $.Valuez.y }}"

  z would first be evaluated to "{{ $.Values.x }}", and when recursively evaluated once more,
  it would finally be evaluated to "hi".

*/}}
{{- define "evalValue" -}}
{{- if and (kindIs "string" .value ) (and (contains "{{" .value) (contains "}}" .value)) }}
{{- /* We're dealing with a value itself containing a helm template expression that we evaluate at runtime */}}
{{- $evaluatedValue := tpl .value .Root -}}
{{- include "evalValue" (dict "value" $evaluatedValue "Root" .Root) -}}
{{- else if kindIs "bool" .value }}
{{- toString .value | title -}}
{{- else }}
{{- .value -}}
{{- end -}}
{{- end -}}


{{- define "airflow.config.database.sqlalchemy_connstr" -}}
{{- /* This allows us to give airflow a command to execute to populate the sql_alchemy_conn value */}}
sql_alchemy_conn_cmd = /opt/airflow/usr/bin/pg_pooler_uri
{{- end -}}

{{- define "airflow.config.core.hostname_callable" -}}
{{- if eq $.Values.config.airflow.config.core.executor "LocalExecutor" }}
{{- /*
  When we are running with the LocalExecutor, the tasks are executed in the scheduler pod
  as subprocesses, meaning that we need to tell airflow to use the scheduler service name
  when using the API to fetch logs for currently running tasks. Indeed, the logs are local
  to the scheduler pod until the task completes, after which they are uploaded to s3.
*/}}
hostname_callable = webserver_config.get_scheduler_service_name
{{- end }}
{{- end }}

{{- define "airflow.config.core.security" }}
{{- if $.Values.kerberos.enabled }}
security = kerberos
{{- end }}
{{- end }}

{{- define "airflow.config.api.auth_backends" }}
{{- if $.Values.kerberos.enabled }}
{{- if not $.Values.devenv.enabled }}
auth_backends = airflow.providers.fab.auth_manager.api.auth.backend.kerberos_auth, airflow.api.auth.backend.session
{{- end }}
{{- end }}
{{- end }}

{{- define "executor_pod._image" -}}
"{{ .Values.docker.registry }}/{{ .Values.app.executor_pod_image }}:{{ .Values.app.executor_pod_image_version }}"
{{- end -}}

{{- define "render_xml_file" -}}
<?xml version="1.0"?>
<?xml-stylesheet type="text/xsl" href="configuration.xsl"?>
<configuration>
{{- range $k, $v := .config }}
  <property>
    <name>{{ $k }}</name>
    <value>{{ $v }}</value>
  </property>
{{- end }}
</configuration>
{{- end }}

{{- define "render_dotconf_file" -}}
{{- range $k, $v := .config }}
{{ $k }}  {{ $v}}
{{- end }}
{{- end }}


{{- define "airflow.pod.host_aliases" }}
{{- with $.Values.host_aliases }}
hostAliases:
{{- range $hostname, $ip := . }}
- ip: {{ $ip }}
  hostnames:
  - {{ $hostname}}
{{- end }}
{{- end }}
{{- end }}

{{- define "airflow.task-pod.resources" }}
{{- with .Values.worker.resources }}
resources:
  requests:
  {{- toYaml .requests | nindent 4 }}
  limits:
  {{- toYaml .limits | nindent 4 }}
{{- end }}
{{- end }}

{{- define "airflow.kubernetes-pod-operator.resources" }}
{{- with .Values.kubernetes_pod_operator.resources }}
resources:
  requests:
  {{- toYaml .requests | nindent 4 }}
  limits:
  {{- toYaml .limits | nindent 4 }}
{{- end }}
{{- end }}

{{- define "app.airflow.env.hadoop" }}
{{- $root := . }}
{{- with .Values.worker.env.hadoop }}
{{ tpl (toYaml .) $root }}
{{- end }}
{{- end }}

{{- define "app.airflow.env.spark" }}
{{- with .Values.worker.env.spark }}
{{ toYaml . }}
{{- end }}
{{- end }}

{{- define "app.airflow.env.kerberos" }}
{{- $profiles := .profiles | default list }}
{{- with .Root.Values.kerberos.env.base }}
{{ toYaml . }}
{{- end }}
{{- if has "keytab" $profiles }}
{{- with .Root.Values.kerberos.env.keytab }}
{{ toYaml . }}
{{- end }}
{{- end }}
{{- end }}

{{- define "kerberos.volumes" }}
{{- $profiles := .profiles | default list }}
{{- if .Root.Values.kerberos.enabled }}
{{- include "app.kerberos.volumes.base" .Root }}
{{- if has "keytab" $profiles }}
{{- include "app.kerberos.volumes.keytab" .Root }}
{{- end }}
{{- end }}
{{- end }}

{{- define "kerberos.volumeMounts" }}
{{- $profiles := .profiles | default list }}
{{- if .Root.Values.kerberos.enabled }}
{{- include "app.kerberos.volumeMounts.base" .Root }}
{{- if has "keytab" $profiles }}
{{- include "app.kerberos.volumeMounts.keytab" .Root }}
{{- end }}
{{- end }}
{{- end }}

{{- define "airflow.task-pod.volumes" }}
{{- /* We only need to add the `volumes:` header if we have volumes to declare in the first place */ -}}
{{- if .profiles }}
{{- if ne .header false }}
volumes:
{{- end }}
{{- end }}
{{- if has "airflow" .profiles }}
{{- include "app.airflow.volumes" .Root }}
{{- end }}
{{- if has "hadoop" .profiles }}
{{- include "app.worker.volumes.hadoop" .Root }}
{{- end }}
{{- if has "spark" .profiles }}
{{- include "app.worker.volumes.spark" .Root }}
{{- end }}
{{- if has "kerberos" .profiles }}
{{- include "kerberos.volumes" (dict "Root" .Root "profiles" .profiles) }}
{{- end }}
{{- if has "geoip" .profiles }}
{{- include "app.worker.volumes.geoip" .Root }}
{{- end }}
{{- end }}

{{- define "airflow.task-pod.volumeMounts" }}
{{- /* We only need to add the `volumeMounts:` header if we have volume to declare in the first place */ -}}
{{- if ne .header false }}
{{- if .profiles}}
volumeMounts:
{{- end }}
{{- end }}
{{- if has "airflow" .profiles }}
{{- include "app.airflow.volumeMounts" .Root }}
{{- end }}
{{- if has "hadoop" .profiles }}
{{- include "app.worker.volumeMounts.hadoop" .Root }}
{{- end }}
{{- if has "spark" .profiles }}
{{- include "app.worker.volumeMounts.spark" .Root }}
{{- end }}
{{- if has "kerberos" .profiles }}
{{- include "kerberos.volumeMounts" (dict "Root" .Root "profiles" .profiles) }}
{{- end }}
{{- if has "geoip" .profiles }}
{{- include "app.worker.volumeMounts.geoip" .Root }}
{{- end }}
{{- end }}

{{- define "airflow.task-pod.env" }}
{{- if ne .header false }}
env:
{{- end }}
{{- if .profiles }}
{{- if has "hadoop" .profiles }}
{{- include "app.airflow.env.hadoop" .Root }}
{{- end }}
{{- if has "spark" .profiles }}
{{- include "app.airflow.env.spark" .Root }}
{{- end }}
{{- if has "kerberos" .profiles }}
{{- include "app.airflow.env.kerberos"  (dict "Root" .Root "profiles" .profiles) }}
{{- end }}
{{- end }}
{{- end }}

{{- define "airflow.worker.extra-config-resource-name" -}}
{{ template "release.name" .Root }}-worker-{{ .directory | replace "/" "-" }}
{{- end -}}

{{- define "kubernetes-executor.pod-template" -}}
{{- $profiles := .profiles | default (list "airflow" "hadoop" "spark" "kerberos" "keytab") -}}
apiVersion: v1
kind: Pod
metadata:
  name: overriden-at-runtime
  labels: {{/* It's important we set the app and release label to have the external_services network policies apply */}}
    {{- include "base.meta.pod_labels" .Root | indent 4 }}
    component: task-pod
    {{- if has "kubeapi" $profiles }}
    kubeapi_enabled: 'True' {{- /* Non default operators, such as KubernetesPodOperator or SparkKubernetesOperator need to talk to the kube API */ -}}
    {{- end }}
spec:
  restartPolicy: Never
  {{- include "airflow.pod.host_aliases" .Root | indent 2 }}
  {{- if has "kubeapi" $profiles }}
  serviceAccountName: {{ template "release.name" .Root }} {{- /* Non default operators, such as KubernetesPodOperator or SparkKubernetesOperator need to create pods */ -}}
  {{- end }}
  {{- include "airflow.task-pod.volumes" (dict "Root" .Root "profiles" $profiles) | indent 2 }}
  {{- include "pod.priority.low" .Root | indent 2 }}
  containers:
  - name: base
    image: {{ template "executor_pod._image" .Root }}
    imagePullPolicy: {{ .Root.Values.docker.pull_policy }}
    {{- include "app.airflow.env" .Root | indent 4 }}
    {{- include "airflow.task-pod.env" (dict "Root" .Root "header" false "profiles" $profiles) | indent 4 }}
    {{- include "airflow.task-pod.volumeMounts" (dict "Root" .Root "profiles" $profiles) | indent 4 }}
    {{- if has "kubeapi" $profiles }}
    {{- include "airflow.kubernetes-pod-operator.resources" .Root | indent 4 }}
    {{- else }}
    {{- include "airflow.task-pod.resources" .Root | indent 4 }}
    {{- end }}
    {{- include "base.helper.restrictedSecurityContext" .Root | indent 4 }}
{{- end }}

{{- define "kubernetes-pod-operator.pod-template" }}
{{- $profiles := .profiles | default list -}}
apiVersion: v1
kind: Pod
metadata:
  labels: {{- /* It's important we set the app and release label to have the external_services network policies apply */ -}}
    {{- include "base.meta.pod_labels" .Root | indent 4 }}
    component: task-pod
spec:
  restartPolicy: Never
  {{- include "airflow.task-pod.volumes" (dict "Root" .Root "profiles" $profiles "header" true) | indent 2 }}
  {{- include "pod.priority.low" .Root | indent 2 }}
  containers:
  - name: base
    image: {{ template "executor_pod._image" .Root }}
    imagePullPolicy: {{ .Root.Values.docker.pull_policy }}
    {{- include "airflow.task-pod.env" (dict "Root" .Root "profiles" $profiles) | indent 4 }}
    {{- include "airflow.env.requests-ca-bundle" .Root | indent 4 }}
    {{- include "airflow.env.s3" .Root | indent 4 }}
    {{- include "airflow.task-pod.volumeMounts" (dict "Root" .Root "profiles" $profiles "header" true) | indent 4 }}
    {{- include "airflow.task-pod.resources" .Root | indent 4 }}
    {{- include "base.helper.restrictedSecurityContext" .Root | indent 4 }}
{{- end }}

{{- define "release.name" }}
{{- if .Values.devenv.enabled }}
{{- template "base.name.release" . }}
{{- else }}
{{- printf "airflow" }}
{{- end }}
{{- end }}

{{- define "devenv.namespace" }}
{{- if .Values.devenv.enabled }}
{{- template "base.name.release" . }}-
{{- end }}
{{- end }}

{{- define "app.airflow.volumes" }}
- name: {{ template "release.name" . }}-config
  configMap:
    name: {{ template "release.name" . }}-config
- name: {{ template "release.name" . }}-webserver-config
  configMap:
    name: {{ template "release.name" . }}-webserver-config
- name: {{ template "release.name" . }}-import-config
  configMap:
    name: {{ template "release.name" . }}-import-config
- name: {{ template "release.name" . }}-bash-executables
  configMap:
    name: {{ template "release.name" . }}-bash-executables
    defaultMode: 0777
- name: {{ template "release.name" . }}-connections-variables
  secret:
    secretName: {{ template "release.name" . }}-connections-variables
- name: {{ template "release.name" . }}-kubernetes-pod-templates
  configMap:
    name: {{ template "release.name" . }}-kubernetes-pod-templates
- name: {{ template "release.name" . }}-logs
  emptyDir: {}
- name: {{ template "release.name" . }}-dags
  persistentVolumeClaim:
    claimName: {{ template "release.name" . }}-dags-pvc
{{- with $.Values.config.airflow.auth.service_token }}
{{- if and .audience .path }}
- name: {{ template "release.name" $ }}-service-token
  projected:
    sources:
    - serviceAccountToken:
        {{- toYaml . | nindent 8 }}
{{- end }}
{{- end }}
{{- end }}

{{- define "app.airflow.volumeMounts" }}
- name: {{ template "release.name" . }}-config
  mountPath: /opt/airflow/airflow.cfg
  subPath: airflow.cfg
- name: {{ template "release.name" . }}-webserver-config
  mountPath: /opt/airflow/auth_manager.py
  subPath: auth_manager.py
- name: {{ template "release.name" . }}-webserver-config
  mountPath: /opt/airflow/webserver_config.py
  subPath: webserver_config.py
- name: {{ template "release.name" . }}-webserver-config
  mountPath: /opt/airflow/airflow_local_settings.py
  subPath: airflow_local_settings.py
- name: {{ template "release.name" . }}-import-config
  mountPath: /opt/airflow/import_helper.py
  subPath: import_helper.py
- name: {{ template "release.name" . }}-import-config
  mountPath: /opt/airflow/airflowfilter
  subPath: airflowfilter
- name: {{ template "release.name" . }}-logs
  mountPath: /opt/airflow/logs
- name: {{ template "release.name" . }}-bash-executables
  mountPath: /opt/airflow/usr/bin
- name: {{ template "release.name" . }}-connections-variables
  mountPath: /opt/airflow/secrets
- name: {{ template "release.name" . }}-dags
  readOnly: true
  mountPath: /opt/airflow/dags
- name: {{ template "release.name" . }}-kubernetes-pod-templates
  mountPath: /opt/airflow/pod_templates
{{- with $.Values.config.airflow.auth.service_token }}
{{- if and .audience .path }}
- name: {{ template "release.name" $ }}-service-token
  mountPath: {{ $.Values._vars.airflow_service_token_dir }}
{{- end }}
{{- end }}
{{- range $patch_id, $patch_params := $.Values.debug.patch }}
{{- if $patch_params }}
- name: {{ template "release.name" $ }}-config
  mountPath: {{ $patch_params.destination }}
  subPath: {{ $patch_id }}
{{- end }}
{{- end }}
{{- end }}

{{- define "app.gitsync.volumes" }}
- name: {{ template "release.name" . }}-dags
  persistentVolumeClaim:
    claimName: {{ template "release.name" . }}-dags-pvc
- name: {{ template "release.name" . }}-sparse-checkout-config
  configMap:
    name: {{ template "release.name" . }}-gitsync-sparse-checkout-file
{{- end }}

{{- define "app.gitsync.volumeMounts" }}
- name: {{ template "release.name" . }}-dags
  mountPath: /dags
- name: {{ template "release.name" . }}-sparse-checkout-config
  mountPath: /etc/gitsync/sparse-checkout.conf
  subPath: sparse-checkout.conf
{{- end }}

{{- define "app.worker.volumes.hadoop" }}
- name: {{ template "release.name" . }}-hadoop-configuration
  configMap:
    name: {{ template "release.name" . }}-hadoop-configuration
{{- end }}

{{- define "app.worker.volumes.geoip" }}
- name: {{ template "release.name" . }}-geoip
  hostPath:
    path: /usr/share/GeoIP
{{- end }}

{{- define "app.worker.volumes.spark" }}
- name: {{ template "release.name" . }}-spark-configuration
  configMap:
    name: {{ template "release.name" . }}-spark-configuration
{{- end }}

{{- define "app.worker.volumeMounts.hadoop" }}
- name: {{ template "release.name" . }}-hadoop-configuration
  mountPath: {{ $.Values._vars.hadoop_conf_dir }}
{{- end }}

{{- define "app.worker.volumeMounts.geoip" }}
- name: {{ template "release.name" . }}-geoip
  mountPath: /usr/share/GeoIP
  readOnly: true
{{- end }}

{{- define "app.worker.volumeMounts.spark" }}
- name: {{ template "release.name" . }}-spark-configuration
  mountPath: {{ $.Values._vars.spark_conf_dir }}
{{- end }}

{{- define "app.kerberos.volumes.base" }}
- name: {{ template "release.name" . }}-kerberos-client-config
  configMap:
    name: {{ template "release.name" . }}-kerberos-client-config
- name: {{ template "release.name" . }}-kerberos-token
  persistentVolumeClaim:
    claimName: {{ template "release.name" . }}-kerberos-token-pvc
{{- end }}

{{- define "app.kerberos.volumes.keytab" }}
- name: {{ template "release.name" . }}-kerberos-keytab
  secret:
    secretName: {{ template "release.name" . }}-kerberos-keytab
{{- end }}

{{- define "app.kerberos.volumeMounts.base" }}
- name: {{ template "release.name" . }}-kerberos-client-config
  mountPath: {{ $.Values._vars.krb5conf }}
  subPath: krb5.conf
- name: {{ template "release.name" . }}-kerberos-token
  mountPath: {{ $.Values._vars.krb5ccdir }}
{{- end }}

{{- define "app.kerberos.volumeMounts.keytab" }}
- name: {{ template "release.name" . }}-kerberos-keytab
  mountPath: /etc/kerberos/keytabs
  readOnly: true
{{- end }}


{{- define "service.envoy" }}
{{- template "release.name" . }}-envoy
{{- end }}


{{- define "service.statsd" }}
{{- template "release.name" . }}-statsd
{{- end }}

{{/*
  This PriorityClass is applied on airflow task pods, as they are safer to evict under resource pressure
  than the airflow core components, or other production-bearing pods.
*/}}
{{- define "pod.priority.low" }}
priorityClassName: low-priority-pod
{{- end }}


{{- define "pod.annotations.secrets-configmap.checksums" }}
checksum/secrets: {{ include "base.helper.resourcesDataChecksum" (dict "resourceFilePath" "/secret.yaml" "Root" $) }}
checksum/configuration: {{ include "base.helper.resourcesDataChecksum" (dict "resourceFilePath" "/configmap.yaml" "Root" $) }}
{{- end }}


{{- define "component.set" -}}
{{- $components := .components -}}
{{- if $components -}}
{{- range $i, $comp := $components -}}
'{{ $comp }}'{{ if lt $i (sub (len $components) 1) }}, {{ end }}
{{- end -}}
{{- end -}}
{{- end -}}

{{- define "networkpolicy.selector.component" }}
{{- if kindIs "slice" .components }}
selector: "app == 'airflow' && release == '{{ .root.Release.Name }}' && component in { {{ include "component.set" (dict "components" .components) }} }"
{{- else }}
selector: "app == 'airflow' && release == '{{ .root.Release.Name }}' && component == '{{ .components }}'"
{{- end }}
{{- end }}


{{- define "statsd.labels.domain" }}
{{- if $.Values.devenv.enabled }}
domain: localhost
{{- else }}
domain: {{ first $.Values.ingress.gatewayHosts.extraFQDNs }}
{{- end }}
{{- end }}
