.PHONY: test app run compare-models

# Run the automated tests.
test:
	swift test

# Build "build/Smart Lookup.app".
app:
	scripts/build-app.sh

# Build the app, quit any running copy, and start it.
run: app
	@# Wait for the old copy to exit: "open" does not start a new one while it is still quitting.
	@pkill -x SmartLookup; for i in $$(seq 50); do pgrep -x SmartLookup >/dev/null || break; sleep 0.1; done
	open "build/Smart Lookup.app"

# Compare models on made-up sentences. Shows the cost and asks before sending anything.
# For example: make compare-models ARGS="--dry-run"
compare-models:
	swift run CompareModels $(ARGS)
