"""The rehearsal of Safe batches on a local node, by the commands that run them on mainnet with `--local`.

`script/verify/rehearse-batch <Script> <campaign> <NAME> [<forge arguments>...]` runs, on the node at foundry.toml's
local alias: `lib/bao-base/run run-script <Script> ... --local --broadcast --batches-file <file>`, which saves the
script's batch; `lib/bao-base/run run-batch <the batch> --transactions-file <file>`, which executes it as its signer;
then `lib/bao-base/run run-verify <campaign> --out <folder> --network mainnet --local --transactions
<NAME>=<hashes>`, the check where it ran, the campaign named by its folder in script/verify/. Each step's output is
saved in the rehearsal's folder. Each campaign's `rehearse --peg <PEG>` names its script, its check and its filter for
a peg.
`script/verify/rehearse-second-genesis [--port <n>]` starts a node, runs the six batches in mainnet order through
them, and stops the node.

Hermetic: copies of the scripts run in a made-up tree whose `lib/bao-base/run` is a stub that records what it is
handed and writes the files run-script and run-batch would, and whose `cast` and `setsid` are stubs on PATH.
"""

import os
import shutil
import stat
import subprocess
from pathlib import Path

HARBOR = Path(__file__).resolve().parents[2]
VERIFY = HARBOR / "script" / "verify"
SCRIPTS = (
    "rehearse-batch",
    "rehearse-second-genesis",
    "gold-silver-emptying-executed/rehearse",
    "empty-markets-to-v4-executed/rehearse",
)
TRANSACTION_A = "0x" + "a" * 64
TRANSACTION_B = "0x" + "b" * 64

# `lib/bao-base/run`: each command it is handed, recorded; run-script writes STUB_BATCHES batch files (1 by default)
# to its --batches-file, run-batch writes the transactions to its --transactions-file; `anvil` marks that it is up and
# waits to be stopped, marking that too.
RUN = r"""
echo "$*" >> "$STUB_LOG"
option() { local name=$1; shift; while [[ $# -gt 0 ]]; do [[ "$1" == "$name" ]] && { echo "$2"; return; }; shift; done; }
case "$1" in
  run-script)
    [[ "$2" != "${STUB_FAILING:-none}" ]] || exit 3
    file=$(option --batches-file "$@")
    : > "$file"
    for ((i = 1; i <= ${STUB_BATCHES:-1}; i++)); do echo "deployments/local/mainnet/batch/${2}_${i}.json" >> "$file"; done
    ;;
  run-batch)
    [[ "$2" != *"${STUB_FAILING:-none}"* ]] || exit 4
    echo "$STUB_TRANSACTIONS" > "$(option --transactions-file "$@")"
    ;;
  run-verify)
    [[ "$2" != "${STUB_FAILING:-none}" ]] || exit 5
    echo "the check ran"
    ;;
  anvil)
    trap 'touch "$STUB_DIR/node-stopped"; exit 0' TERM
    touch "$STUB_DIR/node-up"
    while true; do sleep 0.1; done
    ;;
esac
"""
# `cast block-number` answers while a node is up: the made-up one, or one that STUB_NODE says is already there.
CAST = r"""
[[ "$1" == block-number ]] || exit 1
[[ -n "${STUB_NODE:-}" || -f "$STUB_DIR/node-up" ]] || exit 1
[[ ! -f "$STUB_DIR/node-stopped" ]] || exit 1
echo 100
"""


def rehearse(
    tmp_path: Path, script: str, *arguments: str, environment: dict[str, str] | None = None
) -> tuple[subprocess.CompletedProcess, list[str]]:
    """Run a copy of the script `script` (under script/verify/) in a made-up tree, and return its completed process and
    each command the stub `run` was handed."""
    root = tmp_path / "harbor"
    for name in SCRIPTS:
        copy = root / "script" / "verify" / name
        copy.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy(VERIFY / name, copy)
    stubs = {root / "lib" / "bao-base" / "run": RUN, tmp_path / "stubs" / "cast": CAST}
    for path, body in stubs.items():
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(f"#!/usr/bin/env bash\n{body}")
        path.chmod(path.stat().st_mode | stat.S_IXUSR)
    log = tmp_path / "stub.log"
    done = subprocess.run(
        [str(root / "script" / "verify" / script), *arguments],
        env={
            **os.environ,
            "STUB_TRANSACTIONS": f"{TRANSACTION_A},{TRANSACTION_B}",
            **(environment or {}),
            "PATH": f"{tmp_path / 'stubs'}{os.pathsep}{os.environ['PATH']}",
            "STUB_LOG": str(log),
            "STUB_DIR": str(tmp_path),
        },
        capture_output=True,
        text=True,
        check=False,
        timeout=60,
    )
    return done, log.read_text().splitlines() if log.exists() else []


A_NODE = {"STUB_NODE": "yes"}


def _logs(command: str) -> str:
    """The folder a rehearsal writes in: the one its check's --out names."""
    words = command.split()
    return words[words.index("--out") + 1]


# ── rehearse-batch ──────────────────────────────────────────────────────────────────────────────────


def test_runs_the_script_then_its_batch_then_the_check_given_its_transactions(tmp_path):
    done, commands = rehearse(
        tmp_path, "rehearse-batch", "EmptyA_mainnet", "a-executed", "A_EMPTYING", "--mc", "A", "-vv",
        environment=A_NODE,
    )  # fmt: skip

    assert done.returncode == 0, done.stdout + done.stderr
    deploy, batch, check = commands
    logs = _logs(check)
    assert deploy == (
        f"run-script EmptyA_mainnet --salt harbor_v1 --network mainnet --local --broadcast --batches-file {logs}/batches.txt"
    )
    assert batch == (
        f"run-batch deployments/local/mainnet/batch/EmptyA_mainnet_1.json --transactions-file {logs}/transactions.txt"
    )
    assert check == (
        f"run-verify a-executed --out {logs} --network mainnet --local "
        f"--transactions A_EMPTYING={TRANSACTION_A},{TRANSACTION_B} --mc A -vv"
    )
    assert logs.startswith("tmp/rehearsal/EmptyA_mainnet-"), logs
    # each step's output is saved beside the files it hands on, the check's as the others' are
    assert (tmp_path / "harbor" / logs / "check.log").read_text() == "the check ran\n"


def test_refuses_where_no_node_answers(tmp_path):
    done, commands = rehearse(tmp_path, "rehearse-batch", "EmptyA_mainnet", "a-executed", "A_EMPTYING")

    assert done.returncode == 1
    assert commands == []
    assert "❌ no node answers at foundry.toml's local alias (LOCAL_URL)" in done.stderr, done.stderr


def test_a_script_that_saved_other_than_one_batch_stops_before_the_batch(tmp_path):
    # The check's name names one batch's transactions.
    for count in ("0", "2"):
        case = tmp_path / count
        case.mkdir()
        done, commands = rehearse(
            case, "rehearse-batch", "EmptyA_mainnet", "a-executed", "A_EMPTYING",
            environment={**A_NODE, "STUB_BATCHES": count},
        )  # fmt: skip

        assert done.returncode == 1, count
        assert [command.split()[0] for command in commands] == ["run-script"], commands
        assert f"❌ EmptyA_mainnet saved {count} batches, not one" in done.stderr, done.stderr


def test_a_step_that_fails_stops_the_steps_after_it(tmp_path):
    # the deploy, the batch, then the check: each one's failure is the rehearsal's, its output saved or not
    for number, (failing, ran) in enumerate(
        (
            ("EmptyA_mainnet", ["run-script"]),
            ("EmptyA_mainnet_1", ["run-script", "run-batch"]),
            ("a-executed", ["run-script", "run-batch", "run-verify"]),
        )
    ):
        case = tmp_path / str(number)
        case.mkdir()
        done, commands = rehearse(
            case, "rehearse-batch", "EmptyA_mainnet", "a-executed", "A_EMPTYING",
            environment={**A_NODE, "STUB_FAILING": failing},
        )  # fmt: skip

        assert done.returncode != 0, failing
        assert [command.split()[0] for command in commands] == ran, commands


# ── each campaign's rehearse ────────────────────────────────────────────────────────────────────────


def test_each_campaign_rehearses_a_peg_by_its_script_its_check_and_its_filter(tmp_path):
    # the emptying's check names its reads by the listing of the local node's state files
    local_state = (
        "--state deployments/local/mainnet/harbor_v1.state.json --state lib/bao-base/deployments/mainnet/state.json"
    )
    cases = (
        ("gold-silver-emptying-executed/rehearse", "GOLD", "EmptyMarkets_GOLD_mainnet", "GOLD_EMPTYING", f"{local_state} --match-contract Gold -vv"),
        ("gold-silver-emptying-executed/rehearse", "SILVER", "EmptyMarkets_SILVER_mainnet", "SILVER_EMPTYING", f"{local_state} --match-contract Silver -vv"),
        ("empty-markets-to-v4-executed/rehearse", "GOLD", "UpgradeMarketsToV4_GOLD_mainnet", "GOLD_UPGRADE", "--match-test ^test_gold_ -vv"),
        ("empty-markets-to-v4-executed/rehearse", "USD", "UpgradeMarketsToV4_USD_mainnet", "USD_UPGRADE", "--match-test ^test_usd_ -vv"),
    )  # fmt: skip
    for number, (script, peg, deployed, name, filters) in enumerate(cases):
        case = tmp_path / str(number)
        case.mkdir()
        done, commands = rehearse(case, script, "--peg", peg, environment=A_NODE)

        assert done.returncode == 0, done.stdout + done.stderr
        deploy, _, check = commands
        assert deploy.split()[1] == deployed, deploy
        campaign = script.split("/")[0]
        assert check.startswith(f"run-verify {campaign} "), check
        assert check.endswith(f"--transactions {name}={TRANSACTION_A},{TRANSACTION_B} {filters}"), check


def test_a_peg_the_campaign_has_not_is_refused(tmp_path):
    for script, peg in (
        ("gold-silver-emptying-executed/rehearse", "MCAP"),
        ("empty-markets-to-v4-executed/rehearse", "EUR"),
    ):
        case = tmp_path / peg
        case.mkdir()
        done, commands = rehearse(case, script, "--peg", peg, environment=A_NODE)

        assert done.returncode == 1
        assert commands == []
        assert "❌ --peg takes " in done.stderr and f"not '{peg}'" in done.stderr, done.stderr


# ── rehearse-second-genesis ─────────────────────────────────────────────────────────────────────────


def test_the_second_genesis_runs_each_batch_in_mainnet_order_on_a_node_it_starts_and_stops(tmp_path):
    done, commands = rehearse(tmp_path, "rehearse-second-genesis", "--port", "8599")

    assert done.returncode == 0, done.stdout + done.stderr
    assert commands[0] == "anvil --network mainnet --block latest --state copy --port 8599"
    deployed = [command.split()[1] for command in commands if command.startswith("run-script ")]
    assert deployed == [
        "EmptyMarkets_SILVER_mainnet",
        "EmptyMarkets_GOLD_mainnet",
        "UpgradeMarketsToV4_GOLD_mainnet",
        "UpgradeMarketsToV4_SILVER_mainnet",
        "UpgradeMarketsToV4_MCAP_mainnet",
        "UpgradeMarketsToV4_USD_mainnet",
    ]
    assert len([command for command in commands if command.startswith("run-verify ")]) == 6
    assert (tmp_path / "node-stopped").exists()


def test_the_second_genesis_refuses_a_port_a_node_answers_on(tmp_path):
    done, commands = rehearse(tmp_path, "rehearse-second-genesis", environment=A_NODE)

    assert done.returncode == 1
    assert commands == []
    assert "❌ a node already answers at http://localhost:8545: give another --port" in done.stderr, done.stderr


def test_the_second_genesis_stops_its_node_when_a_rehearsal_fails(tmp_path):
    done, commands = rehearse(
        tmp_path, "rehearse-second-genesis", "--port", "8599", environment={"STUB_FAILING": "EmptyMarkets_GOLD_mainnet"}
    )

    assert done.returncode != 0
    assert [command.split()[1] for command in commands if command.startswith("run-script ")][-1] == (
        "EmptyMarkets_GOLD_mainnet"
    )
    assert (tmp_path / "node-stopped").exists()
