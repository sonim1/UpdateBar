#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORKFLOW="$ROOT/.github/workflows/ci.yml"
[[ -f "$WORKFLOW" ]] || { echo "CI workflow is missing" >&2; exit 1; }

ruby -rpsych -rjson -ropen3 -rtmpdir -rfileutils - "$WORKFLOW" <<'RUBY'
CHECKOUT_ACTION = "actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1"
LANE_IF = "${{ always() }}"
GUARD_IF = "${{ always() && github.event_name == 'pull_request' && (needs.policy.result != 'success' || (needs.policy.outputs.trusted == 'true' && (needs.version.result != 'success' || needs.version.outputs.ready != 'true'))) }}"
CI_REF = "${{ github.event_name == 'pull_request' && github.event.pull_request.head.sha || github.sha }}"
CACHE_SCOPE = "${{ github.event_name == 'pull_request' && needs.policy.outputs.cache_scope || 'push' }}"

def assert(value, message)
  raise "FAIL: #{message}" unless value
end

def copy(value)
  Marshal.load(Marshal.dump(value))
end

def step_map(job)
  grouped = job.fetch("steps").group_by { |step| step["name"] }
  assert(grouped.none? { |name, entries| name.nil? || entries.length != 1 }, "step names must be present and unique")
  grouped.transform_values(&:first)
end

def named_step(job, name)
  matches = job.fetch("steps").select { |step| step["name"] == name }
  assert(matches.length == 1, "#{name} step must be present exactly once")
  matches.first
end

def action_step(job, action)
  matches = job.fetch("steps").select { |step| step["uses"] == action }
  assert(matches.length == 1, "#{action} step must be present exactly once")
  matches.first
end

def run_policy_probe(policy_run, state: "open", merged: "false", head_repository: "sonim1/UpdateBar", association: "OWNER", actor: "sonim1", author: "sonim1")
  Dir.mktmpdir("updatebar-ci-policy-probe") do |directory|
    output = File.join(directory, "github-output")
    environment = {
      "GITHUB_OUTPUT" => output,
      "BASE_REF" => "main",
      "PR_STATE" => state,
      "PR_MERGED" => merged,
      "HEAD_REPOSITORY" => head_repository,
      "REPOSITORY" => "sonim1/UpdateBar",
      "AUTHOR_ASSOCIATION" => association,
      "ACTOR" => actor,
      "AUTHOR_LOGIN" => author,
      "LABELS_JSON" => "[]",
    }
    stdout, stderr, status = Open3.capture3(environment, "bash", "-c", policy_run)
    emitted = File.exist?(output) ? File.binread(output) : ""
    return { stdout: stdout, stderr: stderr, status: status, emitted: emitted }
  end
end

def git!(directory, *arguments)
  stdout, stderr, status = Open3.capture3("git", *arguments, chdir: directory)
  raise "fixture git #{arguments.join(' ')} failed: #{stderr}" unless status.success?

  stdout.strip
end

def run_version_check_probes(version, project_root)
  check = named_step(version, "Check prepared version").fetch("run")
  Dir.mktmpdir("updatebar-ci-read-only-version") do |temp|
    temp = File.realpath(temp)
    checkout = File.join(temp, "checkout")
    FileUtils.mkdir_p(File.join(checkout, "Scripts"))
    FileUtils.mkdir_p(File.join(checkout, "Sources/UpdateBarCLI"))
    helper = "Scripts/prepare-pr-version.sh"
    FileUtils.cp(File.join(project_root, helper), File.join(checkout, helper))
    File.write(File.join(checkout, "version.env"), "UPDATEBAR_VERSION=1.2.3\n")
    File.write(File.join(checkout, "Sources/UpdateBarCLI/UpdateBarVersion.swift"), "base version\n")
    File.write(File.join(checkout, "CHANGELOG.md"), "## Unreleased\n\n- Changes.\n\n## 1.2.3 - 2026-07-20\n\n- Previous release.\n")

    git!(checkout, "init")
    git!(checkout, "config", "user.name", "Fixture")
    git!(checkout, "config", "user.email", "fixture@example.invalid")
    git!(checkout, "add", ".")
    git!(checkout, "commit", "-m", "Base")
    base = git!(checkout, "rev-parse", "HEAD")
    File.write(File.join(checkout, helper), "echo 'Fixture PR helper must not run' >&2\nexit 23\n")
    git!(checkout, "commit", "-am", "Change PR helper")
    output = File.join(temp, "github-output")
    env = {"BASE_SHA" => base, "RELEASE_KIND" => "patch", "RUNNER_TEMP" => temp, "GITHUB_OUTPUT" => output}
    check_head = lambda do
      env["HEAD_SHA"] = git!(checkout, "rev-parse", "HEAD")
      File.write(output, "")
      Open3.capture3(env, "bash", "-c", check, chdir: checkout)
    end
    stdout, stderr, status = check_head.call
    assert(status.exitstatus == 1 && stdout.include?("Run bash Scripts/prepare-pr-version.sh"), "missing preparation must fail with local remediation: #{stdout} #{stderr}")
    assert(File.readlines(output, chomp: true).include?("ready=false"), "base helper must classify unprepared release")
    git!(checkout, "commit", "-am", "Prepare version files")
    stdout, stderr, status = check_head.call
    assert(status.success? && File.readlines(output, chomp: true).include?("ready=true"), "prepared head must pass using the base helper: #{stdout} #{stderr}")
    assert(git!(checkout, "status", "--short").empty?, "checking prepared head must leave repository clean")
  end
end

def run_runtime_probes(workflow)
  jobs = workflow.fetch("jobs")
  policy_run = jobs.fetch("policy").fetch("steps").first.fetch("run")

  open_result = run_policy_probe(policy_run)
  assert(open_result.fetch(:status).success?, "open unmerged trusted PR policy probe must pass")
  assert(open_result.fetch(:emitted) == "trusted=false\nrelease_kind=patch\ncache_scope=trusted\ntrusted=true\n", "open unmerged policy probe must emit trusted patch outputs")

  dependabot_result = run_policy_probe(policy_run, actor: "dependabot[bot]", author: "dependabot[bot]", association: "CONTRIBUTOR")
  assert(dependabot_result.fetch(:status).success?, "Dependabot PR policy probe must enter read-only CI")
  assert(dependabot_result.fetch(:emitted) == "trusted=false\ncache_scope=untrusted\n", "Dependabot must never receive trusted version preparation")

  fork_result = run_policy_probe(policy_run, head_repository: "contributor/UpdateBar", association: "CONTRIBUTOR", actor: "contributor", author: "contributor")
  assert(fork_result.fetch(:status).success?, "fork PR policy probe must enter read-only CI")
  assert(fork_result.fetch(:emitted) == "trusted=false\ncache_scope=untrusted\n", "fork PR must never receive trusted version preparation")

  closed_result = run_policy_probe(policy_run, state: "closed", merged: "false")
  assert(!closed_result.fetch(:status).success? && closed_result.fetch(:status).exitstatus == 65, "closed PR policy probe must fail closed")
  assert(closed_result.fetch(:emitted) == "trusted=false\n", "closed PR policy probe must never emit trust")

  merged_result = run_policy_probe(policy_run, state: "open", merged: "true")
  assert(!merged_result.fetch(:status).success? && merged_result.fetch(:status).exitstatus == 65, "merged PR policy probe must fail closed")
  assert(merged_result.fetch(:emitted) == "trusted=false\n", "merged PR policy probe must never emit trust")

end

def validate(workflow)
  assert(workflow["name"] == "CI", "workflow name must remain CI")
  triggers = workflow["on"]
  assert(triggers.is_a?(Hash) && triggers.keys.sort == %w[pull_request push], "only push and pull_request may trigger CI")
  assert(triggers["push"].nil? || triggers["push"] == {}, "push behavior must remain unrestricted")
  assert(triggers["pull_request"] == {
    "branches" => ["main"],
    "types" => %w[opened reopened synchronize labeled unlabeled],
  }, "pull requests must target main and rerun for the five version-policy activities")
  assert(workflow["permissions"] == { "contents" => "read" }, "workflow permissions must remain read-only")
  assert(workflow["concurrency"] == {
    "group" => "${{ github.workflow }}-${{ github.event_name }}-${{ github.event_name == 'pull_request' && github.event.pull_request.number || github.ref }}",
    "cancel-in-progress" => true,
  }, "concurrency must cancel superseded runs per pull request or push ref")

  jobs = workflow.fetch("jobs")
  assert(jobs.keys == %w[policy version macos linux tui], "job graph must include the isolated TUI runtime matrix")
  assert(!workflow.to_s.include?("secrets.") && !workflow.to_s.include?("create-github-app-token"), "PR CI must not request secrets or App tokens")
  jobs.each_value do |job|
    assert(!job.key?("environment"), "PR CI must not enter a protected environment")
    assert([nil, {}, {"contents" => "read"}].include?(job["permissions"]), "PR jobs must be read-only")
    job.fetch("steps", []).each do |step|
      next unless step.key?("uses")

      assert(step.fetch("uses").match?(/\A[^@]+@[0-9a-f]{40}\z/), "all external actions must use reviewed full SHAs")
    end
  end

  policy = jobs.fetch("policy")
  version = jobs.fetch("version")
  macos = jobs.fetch("macos")
  linux = jobs.fetch("linux")
  tui = jobs.fetch("tui")

  assert(!policy.key?("needs"), "policy must be the first job in the PR dependency graph")
  assert(policy["if"] == "${{ github.event_name == 'pull_request' }}", "policy must be PR-only")
  assert(policy["runs-on"] == "ubuntu-24.04", "policy must use the pinned metadata runner")
  assert(policy["permissions"] == {}, "policy must have no repository permissions")
  assert(policy["outputs"] == {
    "trusted" => "${{ steps.policy.outputs.trusted }}",
    "release_kind" => "${{ steps.policy.outputs.release_kind }}",
    "cache_scope" => "${{ steps.policy.outputs.cache_scope }}",
  }, "policy must expose trust, release kind, and isolated cache scope")
  assert(policy.fetch("steps").length == 1, "policy must contain only its metadata validation step")
  policy_step = policy.fetch("steps").first
  assert(policy_step["name"] == "Validate pull request policy" && policy_step["id"] == "policy" && policy_step["shell"] == "bash", "policy validation step must remain explicit")
  assert(policy_step.keys.sort == %w[env id name run shell], "policy validation must not tolerate errors or receive extra inputs")
  assert(!policy.to_s.include?("uses") && !policy.to_s.include?("checkout") &&
    !policy.to_s.include?("secrets.") && !policy.to_s.match?(/token/i),
    "policy must not check out code or receive a token")
  assert(policy_step["env"] == {
    "BASE_REF" => "${{ github.event.pull_request.base.ref }}",
    "PR_STATE" => "${{ github.event.pull_request.state }}",
    "PR_MERGED" => "${{ github.event.pull_request.merged }}",
    "HEAD_REPOSITORY" => "${{ github.event.pull_request.head.repo.full_name }}",
    "REPOSITORY" => "${{ github.repository }}",
    "AUTHOR_ASSOCIATION" => "${{ github.event.pull_request.author_association }}",
    "ACTOR" => "${{ github.actor }}",
    "AUTHOR_LOGIN" => "${{ github.event.pull_request.user.login }}",
    "LABELS_JSON" => "${{ toJSON(github.event.pull_request.labels.*.name) }}",
  }, "policy must consume only immutable PR metadata")
  policy_run = policy_step.fetch("run")
  [
    "printf 'trusted=false\\n' >> \"$GITHUB_OUTPUT\"",
    "[[ \"$BASE_REF\" != \"main\" ]]",
    "[[ \"$PR_STATE\" != \"open\" ]]",
    "[[ \"$PR_MERGED\" != \"false\" ]]",
    "[[ -z \"$HEAD_REPOSITORY\" ]]",
    "OWNER | MEMBER | COLLABORATOR)",
    '*) trusted_author=false ;;',
    '[[ "$HEAD_REPOSITORY" != "$REPOSITORY" ||',
    '"$ACTOR" == "dependabot[bot]" || "$AUTHOR_LOGIN" == "dependabot[bot]" ||',
    '"$trusted_author" != "true" ]]',
    "printf 'cache_scope=untrusted\\n' >> \"$GITHUB_OUTPUT\"",
    'labels & %w[release:minor release:major]',
    "release_labels.length > 1",
    'release_labels.empty? ? "patch" : release_labels.fetch(0).delete_prefix("release:")',
    "printf 'release_kind=%s\\n' \"$release_kind\" >> \"$GITHUB_OUTPUT\"",
    "printf 'cache_scope=trusted\\n' >> \"$GITHUB_OUTPUT\"",
    "printf 'trusted=true\\n' >> \"$GITHUB_OUTPUT\"",
  ].each do |fragment|
    assert(policy_run.include?(fragment), "policy is missing trust-boundary fragment: #{fragment}")
  end
  assert(!policy_run.include?("CONTRIBUTOR") && !policy_run.include?("FIRST_TIME_CONTRIBUTOR"), "untrusted author associations must remain read-only")
  assert(policy_run.index("printf 'trusted=false") < policy_run.index("[[ \"$BASE_REF\""), "policy must default to untrusted before validation")
  assert(policy_run.index("printf 'trusted=true") > policy_run.index("release_labels.length > 1"), "policy may trust only after state and label validation")

  assert(version["needs"] == "policy", "version must wait for policy")
  assert(version["if"] == "${{ always() && github.event_name == 'pull_request' && needs.policy.result == 'success' && needs.policy.outputs.trusted == 'true' }}", "version must run only for a successful trusted PR policy")
  assert(version["runs-on"] == "ubuntu-24.04", "version must use the pinned Linux runner")
  assert(version["permissions"] == {"contents" => "read"}, "version checkout must receive only read permission")
  assert(version["outputs"] == {
    "ready" => "${{ steps.prepare.outputs.ready }}",
    "release" => "${{ steps.prepare.outputs.release }}",
    "version" => "${{ steps.prepare.outputs.version }}",
  }, "version must expose release readiness and version metadata")
  assert(version.fetch("steps").map { |step| step["name"] } == [
    "Checkout pull request head",
    "Verify pull request head",
    "Check prepared version",
  ], "version steps must be exact and ordered")
  version_steps = step_map(version)
  checkout = version_steps.fetch("Checkout pull request head")
  assert(checkout["uses"] == CHECKOUT_ACTION, "version checkout must use the reviewed SHA")
  assert(checkout["with"] == {
    "ref" => "${{ github.event.pull_request.head.sha }}",
    "fetch-depth" => 0,
    "persist-credentials" => false,
  }, "version must check out the exact PR head with full history and ephemeral read-only credentials")
  verify = version_steps.fetch("Verify pull request head")
  assert(verify["env"] == { "EXPECTED_HEAD_SHA" => "${{ github.event.pull_request.head.sha }}" }, "HEAD verification must receive the event SHA")
  verify_run = verify.fetch("run")
  assert(verify_run.include?('[[ ! "$EXPECTED_HEAD_SHA" =~ ^[0-9a-f]{40}$ ]]') &&
    verify_run.include?('actual_head="$(git rev-parse HEAD)"') &&
    verify_run.include?('[[ "$actual_head" != "$EXPECTED_HEAD_SHA" ]]'),
    "version must verify canonical HEAD against the exact event SHA")

  prepare = version_steps.fetch("Check prepared version")
  assert(prepare["id"] == "prepare" && prepare["shell"] == "bash", "version preparation must expose script outputs")
  assert(prepare["env"] == {
    "BASE_SHA" => "${{ github.event.pull_request.base.sha }}",
    "HEAD_SHA" => "${{ github.event.pull_request.head.sha }}",
    "RELEASE_KIND" => "${{ needs.policy.outputs.release_kind }}",
  }, "version preparation must bind event commits and trusted policy output")
  check_run = prepare.fetch("run")
  assert(check_run.include?('git show "$BASE_SHA:Scripts/prepare-pr-version.sh" > "$helper"') &&
    check_run.include?('bash "$helper" "$BASE_SHA" "$HEAD_SHA" "$RELEASE_KIND" "$GITHUB_OUTPUT"'),
    "version check must run the base commit's helper against the event commits")

  { "macos" => macos, "linux" => linux, "tui" => tui }.each do |name, job|
    assert(job["needs"].is_a?(Array) && job["needs"].sort == %w[policy version], "#{name} must directly wait for policy and version")
    assert(job["if"] == LANE_IF, "#{name} must always materialize as a required check")
    assert(!job.key?("continue-on-error"), "#{name} must not tolerate a failing version guard")
    guard = job.fetch("steps").first
    assert(guard["name"] == "Enforce pull request version gate", "#{name} must start with the explicit version guard")
    assert(guard.keys.sort == %w[env if name run shell], "#{name} guard must contain only reviewed fields")
    assert(guard["if"] == GUARD_IF && guard["shell"] == "bash", "#{name} guard must run for every unready PR state")
    assert(guard["env"] == {
      "POLICY_RESULT" => "${{ needs.policy.result }}",
      "TRUSTED" => "${{ needs.policy.outputs.trusted }}",
      "VERSION_RESULT" => "${{ needs.version.result }}",
      "VERSION_READY" => "${{ needs.version.outputs.ready }}",
    }, "#{name} guard diagnostics must receive dependency state through the environment")
    assert(guard["run"] == <<~SHELL, "#{name} guard must diagnose and fail the required check")
      set -euo pipefail
      echo "pull request version gate is not ready: policy=$POLICY_RESULT trusted=$TRUSTED version=$VERSION_RESULT ready=$VERSION_READY" >&2
      exit 1
    SHELL
    job.fetch("steps").drop(1).each do |step|
      next if name == "macos" && step["name"] == "Upload E2E evidence"
      assert(!step.key?("if"), "#{name} normal steps must retain implicit success gating after the guard")
    end
    ci_checkout = action_step(job, CHECKOUT_ACTION)
    assert(job.fetch("steps").index(ci_checkout) == 1, "#{name} checkout must follow the guard")
    assert(ci_checkout["uses"] == CHECKOUT_ACTION && ci_checkout["with"] == {
      "ref" => CI_REF,
      "persist-credentials" => false,
    }, "#{name} must test the exact event SHA without retaining credentials")
  end

  assert(macos["runs-on"] == "macos-15" && !macos.key?("container"), "macos runner must remain macos-15")
  assert(macos["timeout-minutes"] == 30, "macos quality and GUI checks must have a bounded timeout")
  assert(action_step(macos, "actions/setup-node@949feb2413d6458794dcd2491c4babbbce0c15c1") == {
    "uses" => "actions/setup-node@949feb2413d6458794dcd2491c4babbbce0c15c1",
    "with" => { "node-version" => 24 },
  }, "macos Node tooling must not share an npm cache across trust lanes")
  assert(action_step(macos, "actions/cache@55cc8345863c7cc4c66a329aec7e433d2d1c52a9") == {
    "uses" => "actions/cache@55cc8345863c7cc4c66a329aec7e433d2d1c52a9",
    "with" => {
      "path" => ".build",
      "key" => "macos-spm-#{CACHE_SCOPE}-${{ runner.os }}-${{ hashFiles('Package.resolved') }}",
      "restore-keys" => "macos-spm-#{CACHE_SCOPE}-${{ runner.os }}-",
    },
  }, "macos Swift cache must be isolated by trust lane")
  assert(named_step(macos, "Install shellcheck")["run"] == "brew install shellcheck", "macos shellcheck installation must remain unchanged")
  assert(named_step(macos, "Quality gate")["run"] == "SKIP_SIGNED_APPCAST=1 bash Scripts/quality-gate.sh", "macos quality gate command must remain unchanged")
  app_test = named_step(macos, "Test packaged app")
  assert(app_test == {
    "name" => "Test packaged app",
    "run" => 'bash Scripts/app-e2e.sh dist/UpdateBar.app "$RUNNER_TEMP/updatebar-app-e2e.xcresult"',
  }, "macos must execute packaged UI tests without tolerating failures")
  evidence = named_step(macos, "Upload E2E evidence")
  assert(evidence == {
    "name" => "Upload E2E evidence",
    "if" => "${{ always() }}",
    "uses" => "actions/upload-artifact@cf430e030ddbb5b0abf93d22962f4752f3646cd9",
    "with" => {
      "name" => "packaged-app-e2e-#{CI_REF}",
      "path" => "${{ runner.temp }}/updatebar-app-e2e.xcresult",
      "if-no-files-found" => "warn",
      "retention-days" => 7,
    },
  }, "macos must retain exact-SHA E2E evidence even on failure with read-only permissions")
  assert(macos.fetch("steps").last(3) == [named_step(macos, "Quality gate"), app_test, evidence], "packaged UI tests must follow the quality gate that builds the app and block CI/release on failure")

  assert(linux["runs-on"] == "ubuntu-latest" && linux["container"] == "swift:6.0", "linux runner and Swift container must remain unchanged")
  assert(action_step(linux, "actions/cache@55cc8345863c7cc4c66a329aec7e433d2d1c52a9") == {
    "uses" => "actions/cache@55cc8345863c7cc4c66a329aec7e433d2d1c52a9",
    "with" => {
      "path" => ".build",
      "key" => "linux-spm-#{CACHE_SCOPE}-${{ runner.os }}-${{ hashFiles('Package.resolved') }}",
      "restore-keys" => "linux-spm-#{CACHE_SCOPE}-${{ runner.os }}-",
    },
  }, "linux Swift cache must be isolated by trust lane")
  assert(named_step(linux, "Install quality gate dependencies")["run"] == "apt-get update\napt-get install -y nodejs ruby shellcheck\n", "linux quality dependencies must remain unchanged")
  assert(named_step(linux, "Trust the checked-out workspace")["run"] == 'git config --global --add safe.directory "$GITHUB_WORKSPACE"', "linux safe-directory command must remain unchanged")
  assert(named_step(linux, "Quality gate")["run"] == "SKIP_MENUBAR_SMOKE=1 SKIP_TUI_SMOKE=1 SKIP_TUI_INPUT=1 SKIP_SIGNED_APPCAST=1 bash Scripts/quality-gate.sh", "linux quality gate command must remain unchanged")

  assert(tui["runs-on"] == "ubuntu-24.04", "TUI runtime checks must use an isolated Linux runner")
  assert(tui["timeout-minutes"] == 10, "TUI runtime checks must have a bounded timeout")
  assert(tui["strategy"] == {
    "fail-fast" => false,
    "matrix" => { "node-version" => ["22.13.0", "22.x", "24.x", "26.x"] },
  }, "TUI must test its minimum Node runtime and every supported release line independently")
  assert(tui.fetch("steps").length == 4, "TUI runtime checks must only guard, checkout, install Node, and run the smoke")
  assert(action_step(tui, "actions/setup-node@949feb2413d6458794dcd2491c4babbbce0c15c1") == {
    "uses" => "actions/setup-node@949feb2413d6458794dcd2491c4babbbce0c15c1",
    "with" => { "node-version" => "${{ matrix.node-version }}" },
  }, "TUI must use each matrix runtime without sharing an npm cache")
  assert(named_step(tui, "TUI runtime checks") == {
    "name" => "TUI runtime checks",
    "run" => "bash Scripts/tui-smoke-test.sh",
  }, "TUI matrix must execute the real install, typecheck, tests, lint, build, and package checks")
end

workflow = Psych.safe_load(File.binread(ARGV.fetch(0)), permitted_classes: [], permitted_symbols: [], aliases: false)
root = File.expand_path("../..", File.dirname(ARGV.fetch(0)))
package = JSON.parse(File.binread(File.join(root, "tui/package.json")))
lock = JSON.parse(File.binread(File.join(root, "tui/package-lock.json")))
assert(package.fetch("engines") == { "node" => "^22.13.0 || >=24.0.0" }, "TUI Node support must satisfy the locked runtime and development dependencies")
assert(lock.fetch("packages").fetch("").fetch("engines") == package.fetch("engines"), "TUI lockfile and package runtime requirements must agree")
validate(workflow)
run_runtime_probes(workflow)
run_version_check_probes(workflow.fetch("jobs").fetch("version"), root)

mutations = {
  "unbounded packaged UI job" => ->(value) {
    value.fetch("jobs").fetch("macos").delete("timeout-minutes")
  },
  "packaged UI tests omitted" => ->(value) {
    value.fetch("jobs").fetch("macos").fetch("steps").reject! { |step| step["name"] == "Test packaged app" }
  },
  "packaged UI failure tolerated" => ->(value) {
    named_step(value.fetch("jobs").fetch("macos"), "Test packaged app")["continue-on-error"] = true
  },
  "packaged UI bypasses failed build" => ->(value) {
    named_step(value.fetch("jobs").fetch("macos"), "Test packaged app")["if"] = "${{ always() }}"
  },
  "packaged UI runs before packaging" => ->(value) {
    steps = value.fetch("jobs").fetch("macos").fetch("steps")
    steps[-3], steps[-2] = steps[-2], steps[-3]
  },
  "failed UI evidence omitted" => ->(value) {
    named_step(value.fetch("jobs").fetch("macos"), "Upload E2E evidence").delete("if")
  },
  "unpinned E2E upload" => ->(value) {
    named_step(value.fetch("jobs").fetch("macos"), "Upload E2E evidence")["uses"] = "actions/upload-artifact@v4"
  },
  "unsupported macOS Node runtime" => ->(value) {
    action_step(value.fetch("jobs").fetch("macos"), "actions/setup-node@949feb2413d6458794dcd2491c4babbbce0c15c1").fetch("with")["node-version"] = 20
  },
  "missing minimum Node runtime" => ->(value) {
    value.fetch("jobs").fetch("tui").fetch("strategy").fetch("matrix").fetch("node-version").delete("22.13.0")
  },
  "fail-fast hides runtime failures" => ->(value) {
    value.fetch("jobs").fetch("tui").fetch("strategy")["fail-fast"] = true
  },
  "TUI merge-ref checkout" => ->(value) {
    action_step(value.fetch("jobs").fetch("tui"), CHECKOUT_ACTION).fetch("with")["ref"] = "${{ github.ref }}"
  },
  "TUI smoke omitted" => ->(value) {
    named_step(value.fetch("jobs").fetch("tui"), "TUI runtime checks")["run"] = "npm --prefix tui run build"
  },
  "PR target branch" => ->(value) { value.fetch("on").fetch("pull_request")["branches"] = ["develop"] },
  "PR activity list" => ->(value) { value.fetch("on").fetch("pull_request")["types"].delete("labeled") },
  "workflow write permission" => ->(value) { value.fetch("permissions")["contents"] = "write" },
  "cross-run concurrency" => ->(value) { value.fetch("concurrency")["group"] = "CI" },
  "version before policy" => ->(value) { value.fetch("jobs").fetch("version").delete("needs") },
  "fork privilege escalation" => ->(value) {
    step = value.fetch("jobs").fetch("policy").fetch("steps").first
    step["run"] = step.fetch("run").sub('[[ "$HEAD_REPOSITORY" != "$REPOSITORY" ||', '[[ -z "$HEAD_REPOSITORY" ||')
  },
  "closed PR acceptance" => ->(value) {
    step = value.fetch("jobs").fetch("policy").fetch("steps").first
    step["run"] = step.fetch("run").sub('[[ "$PR_STATE" != "open" ]]', '[[ -z "$PR_STATE" ]]')
  },
  "merged PR acceptance" => ->(value) {
    step = value.fetch("jobs").fetch("policy").fetch("steps").first
    step["run"] = step.fetch("run").sub('[[ "$PR_MERGED" != "false" ]]', '[[ -z "$PR_MERGED" ]]')
  },
  "untrusted association privilege escalation" => ->(value) {
    step = value.fetch("jobs").fetch("policy").fetch("steps").first
    step["run"] = step.fetch("run").sub('*) trusted_author=false ;;', '*) trusted_author=true ;;')
  },
  "Dependabot privilege escalation" => ->(value) {
    step = value.fetch("jobs").fetch("policy").fetch("steps").first
    step["run"] = step.fetch("run").sub('"$ACTOR" == "dependabot[bot]" || "$AUTHOR_LOGIN" == "dependabot[bot]" ||', '"$ACTOR" == "not-dependabot" || "$AUTHOR_LOGIN" == "not-dependabot" ||')
  },
  "release label conflict" => ->(value) {
    step = value.fetch("jobs").fetch("policy").fetch("steps").first
    step["run"] = step.fetch("run").sub("release_labels.length > 1", "release_labels.length > 2")
  },
  "version job can write" => ->(value) {
    value.fetch("jobs").fetch("version").fetch("permissions")["contents"] = "write"
  },
  "version job receives a secret" => ->(value) {
    value.fetch("jobs").fetch("version")["env"] = {"CREDENTIAL" => "${{ secrets.VERSION_GITHUB_APP_PRIVATE_KEY }}"}
  },
  "version credentials persist" => ->(value) {
    action_step(value.fetch("jobs").fetch("version"), CHECKOUT_ACTION).fetch("with")["persist-credentials"] = true
  },
  "merge-ref checkout" => ->(value) {
    step_map(value.fetch("jobs").fetch("version")).fetch("Checkout pull request head").fetch("with")["ref"] = "${{ github.ref }}"
  },
  "shallow version checkout" => ->(value) {
    step_map(value.fetch("jobs").fetch("version")).fetch("Checkout pull request head").fetch("with")["fetch-depth"] = 1
  },
  "merge-ref macOS test" => ->(value) {
    action_step(value.fetch("jobs").fetch("macos"), CHECKOUT_ACTION).fetch("with")["ref"] = "${{ github.ref }}"
  },
  "version check uses head helper" => ->(value) {
    step = named_step(value.fetch("jobs").fetch("version"), "Check prepared version")
    step["run"] = step.fetch("run").sub('$BASE_SHA:Scripts/prepare-pr-version.sh', '$HEAD_SHA:Scripts/prepare-pr-version.sh')
  },
  "job-level skip bypass" => ->(value) {
    value.fetch("jobs").fetch("macos")["if"] = "${{ github.event_name == 'push' || needs.version.outputs.ready == 'true' }}"
  },
  "job tolerates guard failure" => ->(value) {
    value.fetch("jobs").fetch("linux")["continue-on-error"] = true
  },
  "missing direct policy dependency" => ->(value) {
    value.fetch("jobs").fetch("linux")["needs"] = ["version"]
  },
  "missing required-check guard" => ->(value) {
    value.fetch("jobs").fetch("macos").fetch("steps").shift
  },
  "non-failing required-check guard" => ->(value) {
    guard = value.fetch("jobs").fetch("linux").fetch("steps").first
    guard["run"] = guard.fetch("run").sub("exit 1", "exit 0")
  },
  "guard ignores policy failure" => ->(value) {
    guard = value.fetch("jobs").fetch("macos").fetch("steps").first
    guard["if"] = guard.fetch("if").sub("needs.policy.result != 'success' || ", "")
  },
  "normal checkout bypasses failed guard" => ->(value) {
    action_step(value.fetch("jobs").fetch("linux"), CHECKOUT_ACTION)["if"] = "${{ always() }}"
  },
  "changed macOS quality command" => ->(value) {
    value.fetch("jobs").fetch("macos").fetch("steps").find { |step| step["name"] == "Quality gate" }["run"] = "bash Scripts/quality-gate.sh"
  },
  "changed Linux quality command" => ->(value) {
    value.fetch("jobs").fetch("linux").fetch("steps").find { |step| step["name"] == "Quality gate" }["run"] = "bash Scripts/quality-gate.sh"
  },
}

mutations.each do |name, mutate|
  changed = copy(workflow)
  mutate.call(changed)
  assert(changed != workflow, "mutation did not alter workflow: #{name}")
  begin
    validate(changed)
  rescue RuntimeError
    next
  end
  raise "FAIL: validator accepted mutation: #{name}"
end

puts "CI workflow tests passed (#{mutations.length} security mutations rejected; 7 runtime probes passed)"
RUBY

exit 0
