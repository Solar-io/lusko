# Security policy

## Reporting a vulnerability

Please report security problems privately, using GitHub's "Report a vulnerability"
button on the repository's Security tab (private vulnerability reporting). Do not open a
public issue or discussion for a vulnerability.

Include what you found, how to reproduce it (a sheet that triggers it is ideal), and the
version shown in Settings > About. You will get an acknowledgement, and a fix will be
released before the details are made public.

## Scope

JotCalc runs entirely in your browser. The areas most relevant to security are the
calculation engine (it evaluates text you type or paste, in a web worker), sheet import
and export, and the handling of data fetched from the exchange-rate services.

## Supported versions

Only the latest release is supported.
