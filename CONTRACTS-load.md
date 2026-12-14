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

## 5. Mac hardware and battery

“Check Mac details” makes a one-time request on the selected paired Mac. Protocol 2, app only, alongside other commands, never stored. Command 357 is the empty `ReadMachineFacts read_machine_facts`. Result 222 is `MachineFacts machine_facts`. This read does not start load history. It sends no serial numbers, account names, terminal contents or process data. Never forward system output as an error.

Read `/usr/sbin/sysctl -n hw.model machdep.cpu.brand_string hw.physicalcpu hw.memsize kern.osproductversion` and `/usr/bin/pmset -g batt` concurrently through the machine runner with `MACHINE_READ_TIMEOUT`. Report `model_identifier` as the exact hardware identifier, `processor` as the CPU brand, `physical_cores`, `memory_bytes` and `os_version`. Each label must fit `DEVICE_NAME_MAX`. Empty text and zero hardware measurements mean unavailable. Report optional `on_battery` only for AC or battery power. Optional `battery_percent` is the charge from a unique internal battery between 0 and 100 inclusive. Do not infer the lid position, charge or source from other fields. Use the host’s UTC clock for `measured_ms`. Allow partial answers. A non-Mac or no known facts gives FAILED_PRECONDITION.

Show the reporting Mac, timestamp, known values and a warning that long jobs can run down a battery while on battery power. A refresh is an explicit new request. Keep the engine build from the matching welcome. Do not retain the result after disconnection, a change of identity or leaving the panel.
