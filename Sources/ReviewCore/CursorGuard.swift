import Foundation

// The guard of a Cursor review: a `preToolUse` hook script, written into the run's own runner folder. Cursor's write
// allow rules do not confine writes, and `git diff --output=<file>` writes under any git allow rule, so this script
// is the limit: it answers every tool call of the lead and of every subagent. It fails closed (a parse error, a missing
// config, an unknown tool or a shape it does not expect is refused), allows a write only inside the run's scratch
// folder, allows a shell command only when each of its parts is one of the programs the Claude path allows, and
// appends one line per call to `cursor-events.jsonl` for the live lanes. It never logs the hook input's `user_email`
// (it never reads that key) and never logs a command line: a shell step is logged as its program only.
// No AppKit, no network.

public enum CursorGuard {
    /// Written as `guard.mjs`; its settings come from `guard-config.json` beside it (see `CursorRunner.guardConfig`).
    public static let source = #"""
    // AI Notch: write and shell guard for a Cursor review (generated per run; do not edit).
    import { readFileSync, appendFileSync, realpathSync } from 'node:fs';
    import { basename, dirname, isAbsolute, join, relative, resolve, sep } from 'node:path';
    import { fileURLToPath } from 'node:url';

    let config = null;
    let input = null;
    let attempt = '';

    function reply(permission, message) {
      const out = permission === 'allow' ? { permission: 'allow' } : { permission: 'deny', user_message: message, agent_message: message };
      process.stdout.write(JSON.stringify(out) + '\n');
      process.exit(0);
    }

    class Refuse extends Error {}
    const refuse = (why) => { throw new Refuse(why); };

    function note(tool, target, decision, extra) {
      try {
        if (!config || !config.events) return;
        const line = { ts: Date.now() / 1000, conversation_id: String(input && input.conversation_id || ''), tool: String(tool || ''), target: String(target || '').replace(/\s+/g, ' ').slice(0, 200), decision };
        if (extra) line.path = String(extra).slice(0, 300);
        appendFileSync(config.events, JSON.stringify(line) + '\n');
      } catch {}
    }

    // The deepest existing ancestor's real path plus the rest: a symlink cannot lead out of the scratch folder.
    function realish(p) {
      let cur = resolve(p);
      const rest = [];
      for (;;) {
        try { return join(realpathSync(cur), ...rest.reverse()); } catch {
          const parent = dirname(cur);
          if (parent === cur) return resolve(p);
          rest.push(basename(cur));
          cur = parent;
        }
      }
    }
    const inside = (p, dir) => p === dir || p.startsWith(dir.endsWith(sep) ? dir : dir + sep);

    function writeTarget(p) {
      if (typeof p !== 'string' || !p || p.includes('\0') || p.startsWith('~')) refuse('a write needs a plain absolute path');
      let abs = p;
      if (!isAbsolute(p)) {
        if (typeof input.cwd === 'string' && isAbsolute(input.cwd)) abs = join(input.cwd, p);
        else refuse('a write needs an absolute path');
      }
      const real = realish(abs);
      const scratch = realish(config.scratch);
      if (!inside(real, scratch)) refuse('writes are limited to the review folder');
      if (inside(real, realish(config.runner))) refuse('the review runner is read-only');
      const rel = relative(scratch, real);
      const top = rel.split(sep)[0];
      if (top === 'wt') refuse('the checkout under review is read-only');
      if (rel && !rel.includes(sep) && (config.protected || []).includes(rel)) refuse('that file belongs to the app');
      return real;
    }

    function patchPaths(toolInput) {
      const found = [];
      const visit = (v) => {
        if (typeof v === 'string') {
          for (const m of v.matchAll(/^\*\*\* (?:Add|Update|Delete) File: (.+)$/gm)) found.push(m[1].trim());
          for (const m of v.matchAll(/^\*\*\* Move to: (.+)$/gm)) found.push(m[1].trim());
        } else if (v && typeof v === 'object') for (const x of Object.values(v)) visit(x);
      };
      visit(toolInput);
      return found;
    }

    // A shell command as parts: quotes are honoured, and anything that could hide a write or a second command
    // (redirects, substitution, expansion, a lone &, subshells, backslashes) is refused outside quotes.
    function splitShell(cmd) {
      const segments = [];
      let words = [], cur = '', has = false, quote = null;
      const word = () => { if (has) { words.push(cur); cur = ''; has = false; } };
      const segment = () => { word(); if (words.length) segments.push(words); words = []; };
      for (let i = 0; i < cmd.length; i++) {
        const c = cmd[i];
        if (quote === "'") { if (c === "'") quote = null; else cur += c; continue; }
        if (quote === '"') {
          if (c === '"') { quote = null; continue; }
          if (c === '$' || c === '`' || c === '\\') refuse('no expansion in a command');
          cur += c; continue;
        }
        if (c === "'") { quote = "'"; has = true; continue; }
        if (c === '"') { quote = '"'; has = true; continue; }
        if (c === ' ' || c === '\t') { word(); continue; }
        if (c === '\n' || c === ';') { segment(); continue; }
        if (c === '&') { if (cmd[i + 1] === '&') { segment(); i++; continue; } refuse('no background jobs'); }
        if (c === '|') { segment(); if (cmd[i + 1] === '|') i++; continue; }
        if (c === '>' || c === '<') refuse('no redirects');
        if (c === '`' || c === '$' || c === '\\' || c === '(' || c === ')') refuse('no substitution or subshell');
        if (c === '#' && !has && cur === '') refuse('no comments');
        cur += c; has = true;
      }
      if (quote) refuse('an unclosed quote');
      segment();
      return segments;
    }

    const GIT_READ = new Set(['log', 'diff', 'show', 'merge-base', 'rev-parse', 'status', 'ls-files', 'ls-tree', 'cat-file', 'grep', 'blame', 'shortlog', 'describe', 'name-rev', 'for-each-ref']);
    const BRANCH_FLAGS = new Set(['--show-current', '-r', '-a', '--all', '--remotes', '--list', '-l', '--contains', '--no-contains', '--merged', '--no-merged', '--points-at', '-v', '-vv', '--verbose', '--abbrev', '--no-abbrev', '--color', '--no-color']);
    const FETCH_FLAGS = new Set(['--quiet', '-q', '--all', '--prune', '--tags', '--no-tags', '--unshallow', '--force', '-f']);
    const BAD_GIT_OPT = /^(--(ou|ex|te|up|op|re(?=ceive))|-O)/;
    const PLAIN_PROGRAMS = new Set(['cd', 'pwd', 'date', 'echo', 'basename', 'dirname', 'ls', 'wc', 'head', 'tail', 'cat', 'grep', 'jq', 'cut', 'tr', 'diff', 'stat']);

    function insideScratch(p) {
      if (typeof p !== 'string' || !p || p.startsWith('-')) return false;
      const abs = isAbsolute(p) ? p : null;
      if (!abs) return false;
      const real = realish(abs);
      const scratch = realish(config.scratch);
      return inside(real, scratch) && !inside(real, realish(config.runner));
    }

    function checkGit(args) {
      let i = 0;
      if (args[0] === '-C') { if (args.length < 3) refuse('git -C needs a folder and a command'); i = 2; }
      const sub = args[i];
      const rest = args.slice(i + 1);
      if (!sub || sub.startsWith('-')) refuse('git: only a plain subcommand');
      for (const a of rest) if (BAD_GIT_OPT.test(a)) refuse('git: that option can write or run a program');
      if (GIT_READ.has(sub)) return;
      if (sub === 'branch') {
        const listing = rest.some((a) => ['--show-current', '--list', '-l', '--contains', '--no-contains', '--merged', '--no-merged', '--points-at'].includes(a));
        for (const a of rest) {
          if (a.startsWith('-')) { if (!BRANCH_FLAGS.has(a) && !/^--(format|sort|abbrev|color)=/.test(a)) refuse('git branch: read-only forms only'); }
          else if (!listing) refuse('git branch: read-only forms only');
        }
        return;
      }
      if (sub === 'remote') { if (rest[0] === 'get-url' && rest.length <= 3) return; refuse('git remote: get-url only'); }
      if (sub === 'fetch') {
        for (const a of rest) { if (a.startsWith('-') && !FETCH_FLAGS.has(a) && !/^--depth=\d+$/.test(a)) refuse('git fetch: plain forms only'); }
        return;
      }
      if (sub === 'worktree') {
        const action = rest[0];
        if (action === 'list' || action === 'prune') return;
        if (action === 'add' || action === 'remove') {
          const paths = rest.slice(1).filter((a) => !a.startsWith('-'));
          const flags = rest.slice(1).filter((a) => a.startsWith('-'));
          if (flags.some((f) => !['--detach', '--force', '-f', '--quiet', '-q', '--no-checkout'].includes(f))) refuse('git worktree: plain forms only');
          if (!paths.length || !insideScratch(paths[0])) refuse('git worktree: only inside the review folder');
          return;
        }
        refuse('git worktree: add, remove, list and prune only');
      }
      refuse('git ' + sub + ' is not allowed');
    }

    function checkSegment(words) {
      const prog = words[0];
      const args = words.slice(1);
      if (prog === config.bbget) {
        if (args.length < 1 || args.length > 2 || !args[0].startsWith('https://api.bitbucket.org/2.0/')) refuse('bbget: Bitbucket API urls only');
        if (args[1] !== undefined && (/[\/\\]/.test(args[1]) || args[1].startsWith('.') || (config.protected || []).includes(args[1]))) refuse('bbget: a plain file name only');
        return;
      }
      switch (prog) {
        case 'git': return checkGit(args);
        case 'rg':
          if (args.some((a) => /^--(pre|hostname-bin)/.test(a))) refuse('rg: that option runs a program');
          return;
        case 'sort':
          if (args.some((a) => /^-[^-]*o/.test(a) || /^--out/.test(a) || /^-T/.test(a))) refuse('sort: no output files');
          return;
        case 'uniq':
          if (args.filter((a) => !a.startsWith('-')).length > 1) refuse('uniq: no output files');
          return;
        case 'sed': {
          const script = args.filter((a) => !a.startsWith('-'))[0] || '';
          if (args[0] !== '-n' || !/^\s*(\$|\d+)?(,(\$|\d+))?\s*p\s*$/.test(script)) refuse("sed: only 'sed -n <from>,<to>p <file>'");
          return;
        }
        case 'awk':
          if (args.some((a) => /system|getline|[>|]|ENVIRON|close\(|^-f$|^--/.test(a))) refuse('awk: no output, no programs');
          return;
        case 'mkdir':
          if (args[0] !== '-p' || args.length < 2 || !args.slice(1).every(insideScratch)) refuse('mkdir -p inside the review folder only');
          return;
        default:
          if (PLAIN_PROGRAMS.has(prog)) return;
          refuse(String(prog).slice(0, 40) + ' is not an allowed command');
      }
    }

    // "git diff", "rg": what a step is called in the lanes. The arguments are never kept.
    function programOf(segments) {
      const words = (segments.find((w) => w[0] !== 'cd') || segments[0] || []).slice();
      if (!words.length) return 'shell';
      let prog = basename(words[0]);
      if (prog === 'git') {
        let i = 1;
        while (i < words.length) { if (words[i] === '-C') { i += 2; continue; } if (words[i].startsWith('-')) { i++; continue; } return 'git ' + words[i]; }
        return 'git';
      }
      return prog;
    }

    function decide() {
      const here = dirname(fileURLToPath(import.meta.url));
      config = JSON.parse(readFileSync(join(here, 'guard-config.json'), 'utf8'));
      for (const key of ['scratch', 'runner', 'events', 'bbget']) if (typeof config[key] !== 'string' || !isAbsolute(config[key])) refuse('guard config is incomplete');
      input = JSON.parse(readFileSync(0, 'utf8'));
      if (!input || typeof input !== 'object' || input.hook_event_name !== 'preToolUse' || typeof input.tool_name !== 'string' || !input.tool_input || typeof input.tool_input !== 'object') refuse('unexpected hook input');
      const tool = input.tool_name;
      const ti = input.tool_input;
      if (/^(Write|Edit|StrReplace|MultiEdit|ApplyPatch|Delete|EditNotebook|NotebookEdit)$/.test(tool)) {
        const paths = tool === 'ApplyPatch' ? patchPaths(ti) : [ti.file_path ?? ti.path ?? ti.target_file ?? ti.notebook_path];
        attempt = basename(String(paths[0] ?? ''));
        if (!paths.length) refuse('a write needs a path');
        let first = '';
        for (const p of paths) { const real = writeTarget(p); first = first || real; }
        return { tool, target: first, path: first };
      }
      if (tool === 'Shell') {
        if (typeof ti.command !== 'string' || !ti.command.trim()) refuse('an empty command');
        attempt = ti.command.trim().split(/\s+/).slice(0, ti.command.trim().startsWith('git') ? 2 : 1).map((w) => basename(w)).join(' ');
        const segments = splitShell(ti.command);
        if (!segments.length) refuse('an empty command');
        for (const words of segments) checkSegment(words);
        return { tool, target: programOf(segments) };
      }
      if (tool === 'Read') return { tool, target: ti.file_path ?? ti.path ?? '', path: ti.file_path ?? ti.path };
      if (tool === 'Grep') return { tool, target: String(ti.pattern ?? '').split('\n')[0].slice(0, 80), path: ti.file_path ?? ti.path };
      if (tool === 'Glob') return { tool, target: String(ti.glob_pattern ?? ti.pattern ?? '').slice(0, 80) };
      if (tool === 'Task') return { tool, target: String(ti.subagent_type ?? ti.description ?? '').slice(0, 80) };
      if (['TodoWrite', 'SemanticSearch', 'ReadLints', 'LS', 'ListDir'].includes(tool)) return { tool, target: '' };
      refuse(tool.slice(0, 40) + ' is not available in a review');
    }

    try {
      const seen = decide();
      note(seen.tool, seen.target, 'allow', seen.path);
      reply('allow');
    } catch (error) {
      const why = error instanceof Refuse ? error.message : 'the review guard could not read this call';
      note(input && typeof input.tool_name === 'string' ? input.tool_name : 'unknown', attempt, 'deny: ' + why);
      reply('deny', 'Blocked by the AI Notch review guard: ' + why + '.');
    }
    """#
}
