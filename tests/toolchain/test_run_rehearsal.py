"""`script/verify/run-rehearsal` rehearses batches on the local node by the commands that run them on mainnet, with
`--local`.

For each script it runs `script/run-script <Script> --salt <salt> --network <net> --local --broadcast`, which saves the
script's batches and ends naming a `script/run-batch <file>` command for each; then each of those commands, as the
batch's signer would; and takes the script's window from the windows `run-batch` prints. Then it runs each check by
`script/verify/run-campaign-test <campaign> <log> --network <net> --local --window <W>=<before>:<after>...`. It starts
no node: it runs on the one foundry.toml's local alias names.

Hermetic: a copy of the runner runs in a made-up tree whose `script/run-script`, `script/run-batch` and
`script/verify/run-campaign-test` are stubs that record what they are handed, and `cast` is a stub on PATH. The node's
block is a file, from 100: each stub run-script moves it on by 5 (its deploys) and each stub run-batch by 10.
"""

import os
import shutil
import stat
import subprocess
from pathlib import Path

HARBOR = Path(__file__).resolve().parents[2]
RUNNER = HARBOR / "script" / "verify" / "run-rehearsal"

STUBS = {
    "script/run-script": (
        'echo "run-script $*" >> "$STUB_LOG"\n'
        'echo $(( $(cat "$STUB_DIR/block") + 5 )) > "$STUB_DIR/block"\n'
        '[[ "$1" != "${STUB_FAILING_SCRIPT:-}" ]] || exit 3\n'
        '[[ "$1" != "${STUB_SCRIPT_SAVING_NONE:-}" ]] || exit 0\n'
        'echo "  Next, as each batch\'s signer on the node, in this order:" >&2\n'
        'for i in $(seq "${STUB_BATCHES_PER_SCRIPT:-1}"); do\n'
        '  echo "    script/run-batch deployments/local/mainnet/batch/${1}_T_${i}.json" >&2\n'
        "done\n"
    ),
    "script/run-batch": (
        'echo "run-batch $*" >> "$STUB_LOG"\n'
        'before=$(cat "$STUB_DIR/block")\n'
        'echo $(( before + 10 )) > "$STUB_DIR/block"\n'
        '[[ "$1" != *"${STUB_FAILING_BATCH:-none}"* ]] || exit 4\n'
        'echo "  Window:   $before:$(( before + 10 ))   (for a check: --window <WINDOW>=$before:$(( before + 10 )))" >&2\n'
    ),
    "script/verify/run-campaign-test": (
        'echo "run-campaign-test $*" >> "$STUB_LOG"\n[[ "$1" != "${STUB_FAILING_CHECK:-}" ]] || exit 5\n'
    ),
    "stubs/cast": '[[ -z "${STUB_NO_NODE:-}" ]] || exit 1\n[[ "$1" == block-number ]] && cat "$STUB_DIR/block"\n',
}


def rehearse(
    tmp_path: Path, *arguments: str, environment: dict[str, str] | None = None
) -> tuple[subprocess.CompletedProcess, list[str], str]:
    """Run a copy of the runner in a made-up tree, and return its completed process, each line the stubs logged, and
    the folder its logs went to."""
    root = tmp_path / "harbor"
    (root / "script" / "verify").mkdir(parents=True)
    shutil.copy(RUNNER, root / "script" / "verify" / "run-rehearsal")
    for relative, body in STUBS.items():
        stub = (tmp_path if relative.startswith("stubs/") else root) / relative
        stub.parent.mkdir(parents=True, exist_ok=True)
        stub.write_text(f"#!/usr/bin/env bash\n{body}")
        stub.chmod(stub.stat().st_mode | stat.S_IXUSR)
    (tmp_path / "block").write_text("100\n")

    log = tmp_path / "stub.log"
    done = subprocess.run(
        [str(root / "script" / "verify" / "run-rehearsal"), *arguments],
        env={
            **os.environ,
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
    lines = log.read_text().splitlines() if log.exists() else []
    logs = [line.split()[2] for line in lines if line.startswith("run-campaign-test ")]
    return done, lines, str(Path(logs[0]).parent) if logs else ""


ON_THE_NODE = ("--network", "mainnet", "--local", "--salt", "harbor_v1")


def test_runs_each_script_then_each_batch_it_saved_then_each_check_with_every_window(tmp_path: Path) -> None:
    # two scripts, each saving two batches, then two checks: a script's window runs from its first batch's block
    # before to its last batch's block after, and leaves out its deploys
    done, lines, logs = rehearse(
        tmp_path,
        *ON_THE_NODE,
        "--script", "EmptyA_mainnet=A_EMPTYING",
        "--script", "UpgradeA_mainnet=A_UPGRADE",
        "--check", "script/verify/a-emptying-executed",
        "--check", "script/verify/a-upgrade-executed",
        environment={"STUB_BATCHES_PER_SCRIPT": "2"},
    )  # fmt: skip

    assert done.returncode == 0, done.stdout + done.stderr
    assert logs.startswith("tmp/rehearsal-"), logs
    batch = "deployments/local/mainnet/batch"
    windows = "--network mainnet --local --window A_EMPTYING=105:125 --window A_UPGRADE=130:150"
    assert lines == [
        "run-script EmptyA_mainnet --salt harbor_v1 --network mainnet --local --broadcast",
        f"run-batch {batch}/EmptyA_mainnet_T_1.json",
        f"run-batch {batch}/EmptyA_mainnet_T_2.json",
        "run-script UpgradeA_mainnet --salt harbor_v1 --network mainnet --local --broadcast",
        f"run-batch {batch}/UpgradeA_mainnet_T_1.json",
        f"run-batch {batch}/UpgradeA_mainnet_T_2.json",
        f"run-campaign-test script/verify/a-emptying-executed {logs}/a-emptying-executed.log {windows}",
        f"run-campaign-test script/verify/a-upgrade-executed {logs}/a-upgrade-executed.log {windows}",
    ]
    # it prints each command it runs, as it would be typed
    assert "  $ script/run-batch deployments/local/mainnet/batch/EmptyA_mainnet_T_1.json" in done.stdout, done.stdout


def test_one_script_with_one_batch_and_one_check(tmp_path: Path) -> None:
    done, lines, logs = rehearse(tmp_path, *ON_THE_NODE, "--script", "EmptyA_mainnet=A_EMPTYING", "--check", "c")

    assert done.returncode == 0, done.stdout + done.stderr
    assert lines[1:] == [
        "run-batch deployments/local/mainnet/batch/EmptyA_mainnet_T_1.json",
        f"run-campaign-test c {logs}/c.log --network mainnet --local --window A_EMPTYING=105:115",
    ]


def test_a_failing_script_stops_the_rehearsal_before_its_batches_and_any_check(tmp_path: Path) -> None:
    # the second script fails: none of its batches is run, nor the third script, nor any check
    done, lines, _ = rehearse(
        tmp_path,
        *ON_THE_NODE,
        "--script", "First_mainnet=FIRST",
        "--script", "Second_mainnet=SECOND",
        "--script", "Third_mainnet=THIRD",
        "--check", "c",
        environment={"STUB_FAILING_SCRIPT": "Second_mainnet"},
    )  # fmt: skip

    assert done.returncode == 3
    assert "❌ Second_mainnet failed (exit 3) - see tmp/rehearsal-" in done.stderr, done.stderr
    assert [line.split()[0:2] for line in lines] == [
        ["run-script", "First_mainnet"],
        ["run-batch", "deployments/local/mainnet/batch/First_mainnet_T_1.json"],
        ["run-script", "Second_mainnet"],
    ]


def test_a_failing_batch_stops_the_rehearsal_before_any_check(tmp_path: Path) -> None:
    # the first of two batches fails: the second is not run, nor any check
    done, lines, _ = rehearse(
        tmp_path,
        *ON_THE_NODE,
        "--script", "EmptyA_mainnet=A_EMPTYING",
        "--check", "c",
        environment={"STUB_BATCHES_PER_SCRIPT": "2", "STUB_FAILING_BATCH": "EmptyA_mainnet_T_1"},
    )  # fmt: skip

    assert done.returncode == 4
    assert "❌ deployments/local/mainnet/batch/EmptyA_mainnet_T_1.json failed (exit 4)" in done.stderr, done.stderr
    assert [line.split()[0] for line in lines] == ["run-script", "run-batch"]


def test_a_script_that_saved_no_batch_stops_the_rehearsal(tmp_path: Path) -> None:
    # a script whose batch is the point of the rehearsal names no run-batch command: there is no window to check
    done, lines, _ = rehearse(
        tmp_path,
        *ON_THE_NODE,
        "--script", "EmptyA_mainnet=A_EMPTYING",
        "--check", "c",
        environment={"STUB_SCRIPT_SAVING_NONE": "EmptyA_mainnet"},
    )  # fmt: skip

    assert done.returncode == 1
    assert "❌ EmptyA_mainnet saved no batch - see tmp/rehearsal-" in done.stderr, done.stderr
    assert [line.split()[0] for line in lines] == ["run-script"]


def test_a_failing_check_lets_the_others_run_and_fails_the_rehearsal(tmp_path: Path) -> None:
    done, lines, _ = rehearse(
        tmp_path,
        *ON_THE_NODE,
        "--script", "EmptyA_mainnet=A_EMPTYING",
        "--check", "first",
        "--check", "second",
        environment={"STUB_FAILING_CHECK": "first"},
    )  # fmt: skip

    assert done.returncode == 1
    assert [line.split()[0:2] for line in lines[2:]] == [
        ["run-campaign-test", "first"],
        ["run-campaign-test", "second"],
    ]
    assert "  ❌ FAIL: (exit 5)  first" in done.stdout
    assert "  ✅ PASS  second" in done.stdout


def test_no_node_stops_the_rehearsal_before_any_script(tmp_path: Path) -> None:
    done, lines, _ = rehearse(
        tmp_path, *ON_THE_NODE, "--script", "A=W", "--check", "c", environment={"STUB_NO_NODE": "1"}
    )

    assert done.returncode == 1
    assert "❌ no node answers at foundry.toml's local alias (LOCAL_URL): start one with script/anvil" in done.stderr
    assert lines == []


def test_a_rehearsal_needs_the_local_node_a_network_a_salt_a_script_and_a_check(tmp_path: Path) -> None:
    # each refused before anything runs
    complete = ["--network", "mainnet", "--local", "--salt", "harbor_v1", "--script", "A=W", "--check", "c"]
    for case, (left_out, refusal) in enumerate(
        (
            (
                ["--local"],
                "❌ a rehearsal runs on the local node (--local): on mainnet, the signers execute each batch",
            ),
            (["--network", "mainnet"], "❌ --network required"),
            (["--salt", "harbor_v1"], "❌ --salt required"),
            (["--script", "A=W"], "❌ at least one --script required"),
            (["--check", "c"], "❌ at least one --check required"),
        )
    ):
        arguments = list(complete)
        for word in left_out:
            arguments.remove(word)
        done, lines, _ = rehearse(tmp_path / str(case), *arguments)
        assert done.returncode == 1, left_out
        assert refusal in done.stderr, done.stderr
        assert lines == [], left_out


def test_a_script_without_its_window_is_refused(tmp_path: Path) -> None:
    for case, written in enumerate(("EmptyA_mainnet", "EmptyA_mainnet=", "=A_EMPTYING")):
        done, lines, _ = rehearse(tmp_path / str(case), *ON_THE_NODE, "--script", written, "--check", "c")
        assert done.returncode == 1
        assert f"❌ --script takes <Script>=<WINDOW>, not '{written}'" in done.stderr, done.stderr
        assert lines == []
