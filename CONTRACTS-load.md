# Machine load

## 1. Collection

The first explicit read starts an in-memory series on that host for this engine run. It records process count, active agent turns and memory use when known. After that it reuses the process samples for the hot rule (CONTRACTS-8 §19.2). No new timer. A read of an existing series just returns the current measurements. The original hot rule, restart checks and Keep awake remain independent. No reads at launch, process names, command lines or paths in the series, persistent settings, per-process history on disk, or data shared between machines.

Keep one reading at most per `HOT_SAMPLE_EVERY`, in ascending host time, for `MACHINE_LOAD_HISTORY` (CONTRACTS.md §5). A clock reversal discards future readings and resets the processor baseline. The series ends with its engine. No sample means no data. Never claim that a missing reading means sleep.

## 2. Measurement

Report the number of parsed processes. Memory usage is 100 minus the free percentage from the existing machine health measurement. Agents are the turns in progress reported by the host. A failed measurement stays absent. Processor usage is an estimate based on the change in processor time for processes observed in both consecutive samples divided by elapsed time and available logical processor count. Ignore ambiguous PIDs, replacement processes and resetting counters. Round to the nearest percent, to a maximum of 100. The first reading and a gap spanning another full sampling interval cannot supply that estimate. Do not retain a process list for every sample. Only the previous PID and numeric counters may be kept privately for the next measurement.

## 3. Wire

Protocol 2, app only, read alongside other commands, never stored. `ReadMachineLoad read_machine_load = 356` is empty. The reply is `MachineLoad machine_load = 221`, with the host's read time and the samples in section 1. Each sample has an epoch time in milliseconds and a positive process count. Agent count, memory percentage and processor percentage are optional. No text. Unknown or absent samples must never be shown as zero readings. A client binds this command and result to the same host and live connection generation. An older host can decline it without affecting any other Machines action.

## 4. Display

The owner can explicitly open Load history from machine detail. Use the Hour, Day, Week and Month windows of testing-ui, anchored to the reporting host's clock. Identify the machine, coverage, age, three-minute sampling cadence, session lifetime and processor estimate. Show only real data. Gaps are empty, each value has its own sample count, and a point can show counts only for a sample that reported them. No extrapolation across gaps or naming unseen processes. No change to a machine's settings.
