# Observed server process trees

Protocol 2 hosts may include `WorkspacePorts.sources` in the snapshot and replacement events of CONTRACTS-6 §11.1. Clear the extension for protocol 1. Old hosts and missing sources give no tree label. This extends Running in CONTRACTS-22 §7.5 with evidence from the existing scan. It makes no claim about the user who started a server.

```proto
message WorkspacePorts {
  string workspace_id = 1;
  repeated ListeningPort ports = 2;
  // Protocol 2, CONTRACTS-running.md. Missing means origin unknown.
  repeated ListenerSource sources = 3;
}

message ListenerSource {
  uint32 port = 1;
  uint32 pid = 2;
  enum Tree {
    TREE_UNSPECIFIED = 0;
    TREE_TERMINAL = 1;
    TREE_AGENT = 2;
  }
  Tree tree = 3;
}
```

Include at most one source per already listed port, in the same order. Only report an observed terminal or agent tree of that workspace if a single nonzero PID accounts for its reachable listener sockets on that port and the scan links it to exactly one kind of verified process root. Multiple addresses for one PID are fine. Omit ambiguous results, conflicts, cycles and port-block-only matches. Do not infer a process tree from a PID alone, a name or port number. Do not change the process scan, listeners, pid, command, port bounds or forwarding rules. Compare both fields of each port report when publishing change events. A snapshot holds no empty workspace list.

An app that receives both a valid port list and its exact matching metadata may show “Terminal process” or “Agent process” on the corresponding live row. Unknown or invalid metadata never grants access, starts, stops or forwards anything. Do not retain earlier labels after a report is replaced or a connection becomes stale.