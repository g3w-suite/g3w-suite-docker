import os
from pathlib import Path
import pty
import shutil
import subprocess
import tempfile


with tempfile.TemporaryDirectory() as directory:
    root = Path(directory)
    script = root / "scripts/makefile/deploy.sh"
    script.parent.mkdir(parents=True)
    shutil.copy(Path(__file__).with_name("deploy.sh"), script)
    initial_env = "WEBGIS_DOCKER_SHARED_VOLUME=/tmp\nWEBGIS_PUBLIC_HOSTNAME=localhost"
    bin_dir = root / "bin"
    bin_dir.mkdir()
    fake_make = bin_dir / "make"
    fake_make.write_text(
        '#!/bin/bash\nprintf "%s\\n" "$*" >> "$TEST_LOG"\n'
        'if [[ "$FAIL_BUILD" == 1 && " $* " == *" build "* ]]; then exit 1; fi\n'
    )
    fake_make.chmod(0o755)
    fake_git = bin_dir / "git"
    fake_git.write_text(
        '#!/bin/bash\n'
        'if [[ "$1" == check-ref-format ]]; then exec "$REAL_GIT" "$@"; fi\n'
        '[[ "$1" == ls-remote ]] || exit 1\n'
        '[[ "$FAIL_REMOTE" != 1 ]] || exit 128\n'
        '[[ "$5" == refs/heads/v4.0.x && "$6" == refs/tags/v4.0.x ]] && exit 0\n'
        '[[ "$5" == refs/heads/known-tag && "$6" == refs/tags/known-tag ]] && exit 0\n'
        'exit 2\n'
    )
    fake_git.chmod(0o755)
    log = root / "calls"
    env = dict(os.environ, PATH=f"{bin_dir}:{os.environ['PATH']}", TEST_LOG=str(log),
               REAL_GIT=shutil.which("git"))

    for answer, branch, tag, fail, expected, saved in (
        ("n", "", "", "0", ["prod"], False),
        ("y", "", "", "0", ["build ENV=prod SUITE_NO_CACHE=True", "prod G3WSUITE_PULL_POLICY=never"], False),
        ("y", "v4.0.x", "v4.0.x", "0", [
            "build ENV=prod SUITE_NO_CACHE=True G3W_SUITE_BRANCH=v4.0.x TAG_IMAGE=v4.0.x",
            "prod TAG_IMAGE=v4.0.x G3WSUITE_PULL_POLICY=never",
        ], True),
        ("y", "", "bad/tag", "0", [], False),
        ("y", "", "v4.0.x", "1", [
            "build ENV=prod SUITE_NO_CACHE=True TAG_IMAGE=v4.0.x",
        ], False),
    ):
        (root / ".env").write_text(initial_env)
        log.write_text("")
        result = subprocess.run(
            ["bash", str(script)],
            input=f"n\nn\n\n{answer}\n{branch}\n{tag}\n",
            text=True,
            capture_output=True,
            env=dict(env, FAIL_BUILD=fail),
        )
        calls = log.read_text().splitlines()
        assert len(calls) == len(expected), (result.stdout, result.stderr, calls)
        assert all(call.endswith(want) for call, want in zip(calls, expected)), calls
        assert (result.returncode != 0) == (fail == "1" or tag == "bad/tag"), result.stderr
        if answer == "y":
            assert "G3W Suite branch (.env: <not set>;" in result.stdout
            assert "Image tag (.env: <not set>;" in result.stdout
        contents = (root / ".env").read_text()
        assert ("TAG_IMAGE=v4.0.x\n" in contents) == saved
        if saved:
            assert "\n\nTAG_IMAGE=v4.0.x\n" in contents

    (root / ".env").write_text(initial_env)
    log.write_text("")
    result = subprocess.run(
        ["bash", str(script)],
        input="n\nn\n\ny\nbad name\nmissing\nknown-tag\n\n",
        text=True,
        capture_output=True,
        env=dict(env, FAIL_BUILD="0"),
    )
    assert result.returncode == 0, result.stderr
    assert "Invalid branch or tag name: bad name" in result.stderr
    assert "Branch or tag not found: missing" in result.stderr
    assert "G3W_SUITE_BRANCH=known-tag" in log.read_text()

    log.write_text("")
    result = subprocess.run(
        ["bash", str(script)],
        input="n\nn\n\ny\nv4.0.x\n",
        text=True,
        capture_output=True,
        env=dict(env, FAIL_REMOTE="1"),
    )
    assert result.returncode != 0
    assert "Unable to check g3w-admin references on GitHub." in result.stderr
    assert not log.read_text()

    (root / ".env").write_text(initial_env + "\nTAG_IMAGE=old\nG3W_SUITE_BRANCH=dev\n")
    result = subprocess.run(
        ["bash", str(script)],
        input="n\nn\n\ny\n\nv4.0.x\n",
        text=True,
        capture_output=True,
        env=dict(env, FAIL_BUILD="0"),
    )
    assert result.returncode == 0, result.stderr
    assert "G3W Suite branch (.env: dev;" in result.stdout
    assert "Image tag (.env: old;" in result.stdout
    contents = (root / ".env").read_text()
    assert contents.count("TAG_IMAGE=") == 1
    assert "\nTAG_IMAGE=v4.0.x\n" in contents

    terminal_env = dict(env, FAIL_BUILD="0", TERM="xterm")
    terminal_env.pop("NO_COLOR", None)
    master, slave = pty.openpty()
    try:
        result = subprocess.run(
            ["bash", str(script)],
            input="n\nn\n\ny\n\n\n",
            text=True,
            stdout=slave,
            stderr=subprocess.PIPE,
            env=terminal_env,
        )
        os.close(slave)
        slave = -1
        output = os.read(master, 65536).decode()
        assert result.returncode == 0, result.stderr
        assert ".env: \033[33mdev\033[0m;" in output
        assert ".env: \033[33mv4.0.x\033[0m;" in output
    finally:
        os.close(master)
        if slave != -1:
            os.close(slave)
