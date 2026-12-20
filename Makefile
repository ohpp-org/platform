.PHONY: help verify production test-phone-host workspace resolver portal mobile native config
help:
	@echo "make production | test-phone-host | verify | resolver | portal | mobile | native (macOS) | config"
	@echo "make workspace DEST=/path/to/a/new/directory"

.NOTPARALLEL:
verify: config portal resolver mobile

config:
	sh -n ca/issue-certs.sh
	sh -n observability/umami/seed-umami.sh
	bash -n observability/umami/verify-analytics.sh
	ruby -ryaml -e 'Dir["observability/**/*.yaml"].each { |file| YAML.parse_stream(File.read(file)) }'
	python3 tools/check.py
	python3 -B tools/test_setup.py

workspace:
	@test -n "$$DEST" || { echo 'Set DEST to a new directory outside the checkout'; exit 1; }
	python3 tools/workspace.py "$$DEST"

production:
	@set -eu; tmp=$$(mktemp -d); trap 'rm -rf "$$tmp"' EXIT; \
	root="$$(realpath "$$tmp")/source"; \
	python3 tools/workspace.py "$$root"; \
	dotnet build "$$root/platform/resolver/src/OHPP.Presentation.Api/OHPP.Presentation.Api.csproj" -c Release

test-phone-host:
	@set -eu; tmp=$$(mktemp -d); trap 'rm -rf "$$tmp"' EXIT; \
	root="$$(realpath "$$tmp")/source"; \
	python3 tools/workspace.py --integration "$$root"; \
	python3 -c 'import subprocess,sys; subprocess.run(["flutter","pub","get"],cwd=sys.argv[1],check=True)' "$$root/platform/client-app"; \
	$(MAKE) -C "$$root" _BANK_OFFLINE_ONLY=1 test-phone-host

resolver:
	@set -eu; tmp=$$(mktemp -d); trap 'rm -rf "$$tmp"' EXIT; \
	tmp=$$(realpath "$$tmp"); \
	python3 tools/workspace.py --tests "$$tmp/source"; \
	dotnet test "$$tmp/source/platform/resolver/Resolver.sln" -c Release -p:ShouldUnsetParentConfigurationAndPlatform=false --filter 'Category!=RequiresDocker' --logger 'trx;LogFileName=platform.trx'; \
	dotnet test "$$tmp/source/platform/lab/OHPP.Lab.Tests.Unit/OHPP.Lab.Tests.Unit.csproj" -c Release --logger 'trx;LogFileName=platform.trx'; \
	python3 tools/results.py "$$tmp/source/platform"

portal:
	npm --prefix portal ci --no-audit --no-fund
	npm --prefix portal run generate-api
	git diff --exit-code HEAD -- portal/src/api/schema.d.ts
	npm --prefix portal run test:unit
	portal/node_modules/.bin/tsc --noEmit -p portal/tsconfig.json

mobile:
	python3 -c 'import subprocess; subprocess.run(["flutter","pub","get"],cwd="client-app",check=True)'
	python3 -c 'import subprocess; subprocess.run(["flutter","analyze","--no-pub","--no-fatal-infos"],cwd="client-app",check=True)'
	python3 -c 'import subprocess; subprocess.run(["flutter","test","--no-pub"],cwd="client-app",check=True)'

native:
	@set -eu; tmp=$$(mktemp -d); trap 'rm -rf "$$tmp"' EXIT; \
	tmp=$$(realpath "$$tmp"); \
	python3 tools/workspace.py --native "$$tmp/source"; \
	swift test --package-path "$$tmp/source/platform/client-app/ios/StrictNativeCore" --scratch-path "$$tmp/build"
