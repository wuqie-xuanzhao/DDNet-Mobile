#!/usr/bin/env python3
import os
import subprocess
import sys

os.chdir(os.path.dirname(__file__) + "/..")

MAX_LINES = 1500
SOURCE_ROOTS = (
	"mobile/android/java/",
	"mobile/harmonyos/lobby/entry/src/main/ets/",
	"mobile/ios/lobby/",
	"src/android/",
	"src/harmonyos/",
	"src/ios/",
	"src/mobile/",
)
SOURCE_SUFFIXES = (
	".c",
	".cc",
	".cpp",
	".ets",
	".h",
	".hpp",
	".java",
	".kt",
	".mm",
	".swift",
)
BASELINE = {
	"mobile/android/java/org/ddnet/client/AdminWorkspace.kt": 1563,
	"mobile/harmonyos/lobby/entry/src/main/ets/pages/Index.ets": 2145,
}


def line_count(filename):
	with open(filename, encoding="utf-8", errors="replace") as file:
		return len(file.read().splitlines())


def tracked_files():
	output = subprocess.check_output(["git", "ls-files", "-z"])
	for filename in output.decode("utf-8").split("\0"):
		if filename.startswith(SOURCE_ROOTS) and filename.endswith(SOURCE_SUFFIXES):
			yield filename


def main():
	errors = 0
	warnings = 0
	for filename in tracked_files():
		count = line_count(filename)
		baseline = BASELINE.get(filename)
		if count > MAX_LINES:
			if baseline is None:
				print(f"::error file={filename},line=1::{filename} has {count} lines; limit is {MAX_LINES}.")
				errors += 1
			elif count > baseline:
				print(
					f"::error file={filename},line=1::{filename} grew from {baseline} to {count} lines; split it instead of growing past {MAX_LINES}.",
				)
				errors += 1
			else:
				print(
					f"::warning file={filename},line=1::{filename} has {count} lines; baseline is {baseline}. Split it before adding more lines.",
				)
				warnings += 1
				if count < baseline:
					print(f"::notice file={filename},line=1::Lower the baseline to {count} lines.")
		elif baseline is not None:
			print(
				f"::warning file={filename},line=1::{filename} is now {count} lines; remove its baseline entry.",
			)
			warnings += 1
	if errors:
		print(f"File length gate failed: {errors} error(s), {warnings} warning(s).")
		return 1
	print(f"File length gate passed: {warnings} warning(s).")
	return 0


if __name__ == "__main__":
	sys.exit(main())
