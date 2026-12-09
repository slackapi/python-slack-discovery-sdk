# AGENTS.md - python-slack-discovery-sdk

## Project Overview

The Slack Discovery SDK for Python (`slack_discovery_sdk`) -- a client for Slack's Discovery API, the `discovery.*` methods that Enterprise orgs and Security and Compliance partners use for eDiscovery, data loss prevention (DLP) and archiving. Calling it needs an Enterprise org with Discovery API access and a token with the Discovery scopes (`discovery:read`, `discovery:write`).

- **Zero runtime dependencies:** `dependencies = []` in `pyproject.toml`. HTTP goes through the standard library's `urllib`.
- **Python Version:** Requires Python 3.7+ as defined in `pyproject.toml`, and CI tests 3.7, so code uses `typing.Optional`, `Dict` and `Union` rather than `X | Y` unions, `list[str]` generics or the walrus operator.

- **Repository**: <https://github.com/slackapi/python-slack-discovery-sdk>
- **Documentation**: <https://slack.com/help/articles/360002079527-A-guide-to-Slacks-Discovery-APIs>
- **PyPI**: <https://pypi.org/project/slack-discovery-sdk/>
- **Current version**: defined in `slack_discovery_sdk/version.py` (referenced by `pyproject.toml` via `[tool.setuptools.dynamic]`); the private `package.json` holds the same version for Changesets

## Environment Setup

A python virtual environment (`venv`) should be activated before running any commands. You can verify the venv is active by checking `echo $VIRTUAL_ENV`. If tools like `ruff`, `mypy` or `pytest` are not found, ask the user to activate the venv.

```bash
# Create a venv (first time only)
python -m venv .venv

# Activate
source .venv/bin/activate

# Install the package (editable) with the testing and dev tool dependencies
./scripts/install.sh
```

`scripts/set_env_vars.sh` does the same and also exports the tokens the live tests and examples need. It's meant to be edited and then run with `source`, so never commit real tokens to it.

## Common Commands

### Pre-submission Checklist

Before considering any work complete, you MUST run these commands in order and confirm they all pass:

```bash
./scripts/format.sh --no-install     # 1. Format
./scripts/lint.sh --no-install       # 2. Lint
./scripts/run_tests.sh <relevant>    # 3. Run relevant tests (see Testing below)
./scripts/run_mypy.sh --no-install   # 4. Type check
```

To run everything at once (installs deps + formats + lints + tests + typechecks):

```bash
./scripts/install_and_run_tests.sh
```

### Testing

Always use the project scripts instead of calling `pytest` directly. `run_tests.sh` runs `format.sh --no-install` first, so it can rewrite files.

```bash
# Run all tests (live tests are skipped without a token)
./scripts/run_tests.sh

# Run a single test file
./scripts/run_tests.sh tests/test_rate_limit_support.py

# Run a single test function
./scripts/run_tests.sh tests/test_base_client.py::TestBaseClient::test_error_response
```

### Formatting, Linting, Type Checking

```bash
# Format -- Ruff formatter (+ lint autofix), configured in pyproject.toml
./scripts/format.sh --no-install

# Lint -- Ruff linter and format check, configured in pyproject.toml
./scripts/lint.sh --no-install

# Type check -- mypy on slack_discovery_sdk/, configured in pyproject.toml
./scripts/run_mypy.sh --no-install
```

Without `--no-install`, `format.sh` and `lint.sh` reinstall `requirements/dev-tools.txt`, and `run_mypy.sh` runs `install.sh`. mypy only installs on Python 3.9+, so type check on the latest supported Python.

### Building

```bash
# Build the sdist and wheel into dist/ and check them with twine
./scripts/build_pypi_package.sh
```

## Critical Conventions

### Zero Runtime Dependencies

The package must keep `dependencies = []`. Never add a runtime dependency to `pyproject.toml`. The client modules never import `slack_sdk`: it's in `requirements/testing.txt` for the live tests, which use its `WebClient` to post the messages and files the Discovery API then reads, and for two of the examples (`DLP_call_pattern.py` and `audit_logs_pattern.py`). mypy checks the examples too, so it needs `slack_sdk` installed. Testing, dev tool and build dependencies go in `requirements/testing.txt`, `requirements/dev-tools.txt` and `requirements/build.txt`, with `python_version` markers where a release drops an old Python (see those files for examples).

### Live Tests Need a Real Enterprise Org

Most tests call the real Discovery API. Their classes are marked `@pytest.mark.live`, and `tests/conftest.py` skips them unless `SLACK_DISCOVERY_SDK_TEST_ENTERPRISE_TOKEN` is set. CI sets no tokens, so it runs only the offline tests. A change to a method's behavior needs a live run against an Enterprise sandbox, set up as in the "Running tests" section of `README.md`.

- Setting the enterprise token un-skips every live class, and some of them also read `SLACK_DISCOVERY_SDK_TEST_BOT_TOKEN`, `SLACK_DISCOVERY_SDK_TEST_TEAM_ID` and `SLACK_DISCOVERY_SDK_TEST_CHANNEL_ID`, so set all four or they fail with a `KeyError`.
- Live tests and the examples (`scripts/run_all.sh`) change the workspace: they post, edit, tombstone and delete messages and files, and create and rename channels. Run them only in a sandbox org.
- Never use real tokens or IDs in committed code.

### Rate Limits Are Handled in the Client

With `rate_limit_error_prevention_enabled` (the default), `BaseDiscoveryClient` throttles requests with a `RateLimiter` before each call, and on an HTTP 429 sleeps for `Retry-After` and retries. The limiter tracks the org-wide limit of 30 requests per second and the per-method limit of 1200 requests per minute, with lower per-method limits in `RateLimiter.DEFAULT_MAX_REQUESTS_PER_MINUTE_FOR_EACH_API_METHOD`. Pass `rate_limit_error_prevention_enabled=False` in tests that use a mock server.

## Architecture

### Module Layout

```text
slack_discovery_sdk/
    client.py              # DiscoveryClient: one method per API method, grouped by family
    base_client.py         # BaseDiscoveryClient: api_call(), urllib requests, proxy, rate limiting, 429 retries
    response.py            # DiscoveryResponse: dict-like, iterates pages, validate() raises on errors
    rate_limit_support.py  # RateLimiter: per-org and per-method call history and sleep durations
    errors.py              # DiscoveryClientError, DiscoveryRequestError, DiscoveryApiError
    oauth.py               # DiscoveryOAuthApp: a local install and OAuth redirect server for getting a token
    proxy_support.py       # Reads HTTPS_PROXY / HTTP_PROXY
    internal_utils.py      # Bool to "1"/"0", user agent, URL joining
    examples/              # Runnable eDiscovery, DLP and audit logs call patterns
app.py                     # Sample script that calls discovery.enterprise.info
oauth.py                   # Sample script that starts DiscoveryOAuthApp
```

The scripts format and lint `slack_discovery_sdk/` and `tests/`, and type check only `slack_discovery_sdk/`, so the root `app.py` and `oauth.py` aren't checked.

### Request Flow

1. A `DiscoveryClient` method collects its arguments into `kwargs` and calls `api_call("discovery.<family>.<method>", http_method=..., params=kwargs)`.
2. `api_call()` pops `token` (a per-call token overrides the client's), drops `None` values, and passes the rest on.
3. `_urllib_api_call()` converts top-level bools to `"1"`/`"0"` and builds the `Authorization: Bearer` headers.
4. `_perform_urllib_http_request()` waits on the rate limiter, sends a form-encoded POST or a GET with a query string, and on an HTTP 429 sleeps and retries.
5. `_urllib_api_call()` parses the body into a `DiscoveryResponse`, and `validate()` raises `DiscoveryApiError` unless the status is 200 and `ok` is true.

Iterating a `DiscoveryResponse` (`for page in client.discovery_users_list(limit=100):`) fetches the next page while `response_metadata.next_cursor` or `offset` is present. For the methods in `_LATEST_OFFSET_APIS` in `response.py`, the returned `offset` is also sent as the next page's `latest`. Later pages go through `fetch_next_page()`, which reuses the first page's headers, calls `_perform_urllib_http_request()` directly and parses the body itself, and `__next__()` then calls `validate()`. It skips the bool conversion in step 3, so a change to steps 3 to 5 may also need to be made in `fetch_next_page()`.

## Key Development Patterns

### Adding a Discovery API Method

Add the method to `DiscoveryClient` in `slack_discovery_sdk/client.py`, in the section for its family (`# discovery.conversations`, `# discovery.chat`, ...):

```python
def discovery_family_method(
    self,
    *,
    token: Optional[str] = None,
    required_param: str,
    optional_param: Optional[str] = None,
    **kwargs,
) -> DiscoveryResponse:
    """One-line description of the method.

    Refer to <the method's reference URL> for more details.
    """
    kwargs.update(
        {
            "token": token,
            "required_param": required_param,
            "optional_param": optional_param,
        }
    )
    return self.api_call("discovery.family.method", http_method="GET", params=kwargs)
```

- All parameters are keyword-only, `token` comes first and defaults to `None`, and `**kwargs` comes last for parameters the client doesn't name yet.
- Every parameter goes into `kwargs`, `None` included: `api_call()` drops the `None` values.
- Read methods use `http_method="GET"`. Methods that change data (`discovery.chat.update`, `discovery.file.tombstone`, `discovery.files.release`, ...) use `"POST"`.
- End the docstring with a link to the method's reference, as the methods around it do.
- If the method pages back in time with `offset` and `latest` (like `discovery.conversations.history`), add it to `_LATEST_OFFSET_APIS` in `response.py`.
- If the method has a lower per-method rate limit, add it to `RateLimiter.DEFAULT_MAX_REQUESTS_PER_MINUTE_FOR_EACH_API_METHOD`.
- Add a test to the live test file for its family, and run it against an Enterprise sandbox. Singular and plural families share a file: `discovery.user.*` and `discovery.users.*` go in `tests/test_users.py`, `discovery.file.*` and `discovery.files.*` in `tests/test_file.py`, and `discovery.draft.*` and `discovery.drafts.*` in `tests/test_draft.py`.
- Add a changeset (see Versioning & Releases below) with `"python-slack-discovery-sdk": minor`.

### Changing the Client Itself

Changes to `base_client.py`, `response.py` or `rate_limit_support.py` get offline tests that run in CI. `tests/test_base_client.py` serves canned responses from a local `HTTPServer` on port 0 and points `base_url` at it. `tests/test_rate_limit_support.py` tests `RateLimiter` directly.

## Test Organization and CI

### Directory Structure

- `tests/test_base_client.py`, `tests/test_rate_limit_support.py` -- Offline tests
- `tests/test_chat.py`, `test_conversations.py`, `test_draft.py`, `test_enterprise.py`, `test_file.py`, `test_users.py` -- Live tests, one file per method family
- `tests/test_rate_limit_scenario.py` -- Live load scenarios, each marked `@pytest.mark.skip` so they run only by hand
- `tests/env_variable_names.py` -- The `SLACK_DISCOVERY_SDK_TEST_*` env variable names
- `tests/conftest.py` -- Skips `live` tests without a token

### CI Pipeline

GitHub Actions (`.github/workflows/ci-build.yml`) runs on every push to `main`, every PR and a daily schedule:

- **Lint** -- `./scripts/lint.sh` on the latest supported Python (`LATEST_SUPPORTED_PY`)
- **Typecheck** -- `./scripts/run_mypy.sh` on the latest supported Python
- **Unit tests** -- `pytest` across the Python 3.7--3.15 matrix
- **Code coverage** -- uploaded to Codecov

## Versioning & Releases

- **Changesets**: A pull request with a change that affects developers adds a `.changeset/<name>.md` file with `"python-slack-discovery-sdk": patch|minor|major` frontmatter and one release-notes sentence, written with `npm ci` and then `npx changeset add`, or by hand. Docs, tests and CI changes usually don't need one. See `.github/maintainers_guide.md` "Updating changesets".
- Each push to `main` with changesets opens or updates a draft release pull request, `chore: release python-slack-discovery-sdk vX.Y.Z`, whose commit comes from `scripts/changeset_version.sh` (`changeset version`, the lockfile sync and `slack_discovery_sdk/version.py`). Merging it runs the [release workflow](.github/workflows/pypi-release.yml), which publishes to PyPI once the `pypi` deployment is approved, then tags `vX.Y.Z`, creates the GitHub Release and posts the release announcement; the maintainer will take care of this, so don't bump the version in a feature PR. Running that workflow by hand on a branch publishes to TestPyPI, or to PyPI for a development release. See `.github/maintainers_guide.md` "Releasing".

## PR and Commit Guidelines

- PRs target the `main` branch
- You MUST run `./scripts/install_and_run_tests.sh` on Python 3.9+ before submitting (it ends with mypy, which doesn't install on 3.7 or 3.8)
- PR template (`.github/PULL_REQUEST_TEMPLATE.md`) requires: Summary and the Requirements checkboxes (contributing guidelines, code of conduct, Salesforce CLA). Contributors outside Slack send issues and feedback through the forms linked in the template and `README.md`.
- Commits should be atomic with descriptive messages. Reference related issue numbers.
