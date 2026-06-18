.PHONY: help up smoke failover down grafana lint tf-plan

help: ## Show this help
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) | \
		awk 'BEGIN{FS=":.*?## "}{printf "\033[36m%-12s\033[0m %s\n", $$1, $$2}'

up: ## Bootstrap the full platform on a local kind cluster
	./scripts/bootstrap-local.sh

smoke: ## Run the end-to-end smoke test
	./scripts/smoke-test.sh

failover: ## Kill the primary and measure failover time
	./scripts/failover-test.sh

grafana: ## Port-forward Grafana to http://localhost:3000 (admin/admin)
	kubectl -n monitoring port-forward svc/monitoring-grafana 3000:80

lint: ## Lint shell scripts and YAML manifests locally
	shellcheck scripts/*.sh
	yamllint -d "{extends: relaxed, rules: {line-length: {max: 160}}}" k8s/ kind/

tf-plan: ## terraform validate + plan (Yandex Cloud path)
	cd terraform && terraform init -backend=false && terraform validate

down: ## Tear down the local kind cluster
	kind delete cluster --name pg-ha
