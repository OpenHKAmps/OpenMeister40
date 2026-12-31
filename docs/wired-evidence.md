# Verify a wired read session offline

[The verifier](../tool/verify_wired.py) uses only the Python standard library. It reads existing files and prints a summary. It does not import the application, open ports, contact a network service, run a probe or write into the evidence directory. Use local, private copies with no concurrent writer. Run from the repository root.

```sh
python3 -B tool/verify_wired.py "$SLOTS"
python3 -B tool/verify_wired.py "$WORKSTATION"
python3 -B tool/verify_wired.py "$BEFORE" "$SLOTS" "$WORKSTATION" "$AFTER"
python3 -B -m unittest tool.test_verify_wired
```

Single-directory mode recognizes a standard four-read report, a `--check-slots` sweep or either `--workstation` or `--faceplate` output. The four-directory check compares one specific experiment, a passive Reverb adjustment between two standard probes with no changes to stored presets. Supply directories in acquisition order. This profile expects only parameter 29 during passive monitoring. Other controller experiments need separate checks.

Exit 0 means the supplied records passed this profile. Exit 1 means malformed, inconsistent or unreadable evidence. Exit 2 flags incomplete or unsupported evidence, including an explicit failure, incomplete sweep or unsupported passive parameter. Neither nonzero outcome is evidence of a successful session. Keep logs private. Output omits file paths, absolute times, identifiers, target descriptions, hashes, screenshots, settings and preset values.

## Checks and limits

- The verifier checks an exact inventory and SHA-256 manifest per capture. It rejects duplicate entries, unexpected filenames, symlinked files and duplicate JSON keys. The standard probe must also match its embedded hashes and event pairs. Digests next to the files can detect accidental changes but cannot authenticate who created them.
- It independently checks manufacturer and direction, command, address, seven-bit data, record field ranges, frame length, terminator and XOR checksum. All bank comparisons cover the complete 4,108-byte frame. Single records include all 32 bytes, even opaque fields.
- The sweep must contain 136 non-overlapping request/reply pairs. After config, panel and bank, it reads zero-based address 127 first, repeats panel and config, checks 0 through 126 in order, then repeats bank, panel and config. Every reply must match the corresponding request and baseline. Reported counts alone are insufficient.
- The [read-only Workstation probe](../tool/probe/workstation.dart) must show panel, config, two banks, panel again, bank and config. This fixed sequence excludes the regular editor’s identity and background checks. The three raw banks, reported hashes, saved backup and the embedded catalog dump must match. The two private catalog envelopes have their own SHA-256 checks. The verifier does not interpret proprietary library fields. The local catalog and optional empty STOP marker are outside the probe manifest. The verifier checks their inventory separately. It hashes any recorded images without assessing their visual content.
- The workstation reports outbound read names and incoming message bytes. It lacks outbound wire bytes and individual request timestamps. Its event times describe receipt order, not round-trip latency. The first panel's changed list depends on prior application state. Subsequent parameter deltas must agree with the wire pair and prior value. Repeated identical values count as duplicates.
- Version 2 requires explicit success, a passive transition within the duration, an appropriate monitor interval or STOP marker, the expected two duplex or four split opens and matching faceplate image presence. Legacy workstation reports have no success flag or start time. The verifier marks completion as **not recorded** and cannot independently establish their chronological position or clean shutdown. A STOP marker alone cannot prove either.
- A four-way comparison checks the available start times, shared route metadata, matching initial panel and config, identical stored banks, the final panel pair and the exact configuration difference. Route labels and matching data cannot establish a serial number, exclude unlogged bus traffic or prove every reply was independently generated.

## Observed evidence

One private wired series passed the four-way comparison. All nine full-bank replies matched. The sweep matched 128 of 128 individually addressed records. Host request-to-reply times for individual records were 22.387 ms minimum, 23.9605 ms median and 39.820 ms maximum. These measurements include software overhead and describe one run.

The legacy workstation log contained seven startup replies and 19 passive GM40 parameter reports, all command `04` with decimal parameter ID 29. Each changed the preceding value. The operator identified the adjusted control as **Reverb**. The follow-up panel had the final reported pair at zero-based record offsets 14 and 15, with all other panel payload bytes unchanged. Extended configuration payload byte 3 changed only at bit 1 (XOR `02`). This observation does not establish the bit's function or causation.

The independent check and synthetic fixtures provide no evidence for physical write, recall, restore, Power Soak or wireless behavior.
