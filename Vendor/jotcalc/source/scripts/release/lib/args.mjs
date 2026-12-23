// Minimal argument parsing shared by the release gates.
// Flags: --rev <range>, --help.

export function parseArgs(argv) {
  const opts = { positional: [], rev: null, help: false };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a === '--rev') {
      if (i + 1 >= argv.length || argv[i + 1].startsWith('--')) throw new Error('--rev needs a value');
      opts.rev = argv[++i];
    } else if (a === '-h' || a === '--help') opts.help = true;
    else if (a.startsWith('--')) throw new Error(`unknown option ${a}`);
    else opts.positional.push(a);
  }
  return opts;
}
