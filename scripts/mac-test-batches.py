"""Run the Mac tests in fresh processes while checking every discovered name."""

import re
import subprocess
import sys


def discover(listing):
    tests = {}
    for line in listing.splitlines():
        match = re.fullmatch(r"[\w./]+[./](\w+)(?:\([^)]*\))?", line)
        if not match or match[1] in tests:
            sys.exit(f"Unrecognized or ambiguous Mac test: {line}")
        tests[match[1]] = line
    if not tests:
        sys.exit("SwiftPM discovered no Mac tests.")
    return tests


def batches(tests, size):
    # Give cards spanning XCTest and Swift Testing a fresh process together.
    def card(name):
        return name.removeprefix("test_").partition("_")[0]

    xctest = {card(name) for name, line in tests.items() if not line.endswith(")")}
    groups = {}
    for name in tests:
        key = card(name)
        # After the planned-stop test, Foundation can wait forever on the
        # second engine's already exited process. Run its check in a fresh process.
        if name == "a09_aStartOnARootWhereAnotherEngineAnswersFailsWithTheCause":
            groups[name] = [name]
        else:
            groups.setdefault(key if key in xctest else None, []).append(name)
    for group in groups.values():
        for start in range(0, len(group), size):
            batch = group[start:start + size]
            pattern = r"[./](" + "|".join(batch) + r")(\(|$)"
            match = re.compile(pattern).search
            if [name for name, line in tests.items() if match(line)] != batch:
                sys.exit(f"Swift filter does not select exactly this batch: {pattern}")
            yield batch, pattern


def verify(batch, output):
    finished = set(re.findall(
        r"^[✔━➜] Test (\w+)\([^)]*\) (?:.*?passed after |skipped\.)", output, re.M
    ))
    finished.update(re.findall(r"^Test Case '-\[[^ ]+ (\w+)\]' passed ", output, re.M))
    if finished != set(batch):
        sys.exit(f"Missing Mac tests: {set(batch) - finished}. Unexpected: {finished - set(batch)}")
    if not re.search(r"^[✔━] Test run with \d+ tests? .*passed after ", output, re.M):
        sys.exit("No passing Swift Testing summary for this batch.")


def main():
    if not re.fullmatch(r"0*[1-9][0-9]*", sys.argv[1]):
        sys.exit("BASTION_MAC_TEST_BATCH_SIZE must be a positive integer.")
    package = ["--package-path", "apple/MacApp"]
    tests = discover(subprocess.check_output(["swift", "test", "list", *package], text=True))
    for index, (batch, pattern) in enumerate(batches(tests, int(sys.argv[1])), 1):
        print(f"Mac batch {index} ({len(batch)} of {len(tests)} tests)", flush=True)
        run = subprocess.run(
            ["swift", "test", *package, "--skip-build", "--no-parallel", "--filter", pattern],
            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
        )
        print(run.stdout, end="")
        if run.returncode:
            sys.exit(f"Mac batch {index} exited with status {run.returncode}.")
        verify(batch, run.stdout)


if __name__ == "__main__":
    main()
