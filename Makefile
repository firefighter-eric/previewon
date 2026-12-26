.PHONY: run app check kernel bench web web-build web-serve web-check web-qa web-bench web-preview
run:
	./script/build_and_run.sh
app:
	./script/build_and_run.sh --build-only
check:
	./script/check.sh
kernel:
	cargo test --offline --locked --workspace
bench:
	./script/swift_with_kernel.sh test -c release --filter preparationBenchmarks
bench: export PREVIEWON_BENCH = 1
web: web-build
	node apps/web/tools/serve.mjs
web-serve:
	node apps/web/tools/serve.mjs
web-build:
	node apps/web/tools/build.mjs
web-check:
	node apps/web/tools/build.mjs --check
	node --test apps/web/tests/*.test.mjs
web-qa:
	node apps/web/tools/build.mjs --qa --check
	node apps/web/tools/serve.mjs --qa
web-bench:
	cargo build --offline --locked --release -p previewon-ffi --target wasm32-unknown-unknown
	node apps/web/tests/bench.mjs
web-preview:
	node apps/web/tools/build.mjs --check --archive
