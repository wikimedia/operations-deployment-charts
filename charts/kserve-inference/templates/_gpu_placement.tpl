{{/*
Fail rendering when a predictor requests an AMD GPU without a required
nodeAffinity term on amd.com/gpu.vram (T441312). The required term lists the
partition sizes the model may run on; preferred terms may order them.

Arguments: (list <service name> <merged container config> <merged predictor config>)
*/}}
{{- define "kserve-inference.assertGpuPlacement" -}}
{{- $name := index . 0 }}{{- $container := index . 1 }}{{- $config := index . 2 }}
{{- $gpu := false }}
{{- range $kind := list "requests" "limits" }}
{{- if ne (dig "resources" $kind "amd.com/gpu" "0" $container | toString) "0" }}{{ $gpu = true }}{{ end }}
{{- end }}
{{- if $gpu }}
{{- $ok := false }}
{{- range (dig "affinity" "nodeAffinity" "requiredDuringSchedulingIgnoredDuringExecution" "nodeSelectorTerms" list $config) }}
{{- range .matchExpressions }}{{ if eq .key "amd.com/gpu.vram" }}{{ $ok = true }}{{ end }}{{ end }}
{{- end }}
{{- if not $ok }}
{{- fail (printf "%s requests amd.com/gpu but has no required nodeAffinity term on amd.com/gpu.vram" $name) }}
{{- end }}
{{- end }}
{{- end -}}
