import {describe, expect, it} from 'vitest';
import {mkdir, mkdtemp, rm, stat} from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import {
  CLIUpdateBarClient,
  SubprocessRunner,
  type CommandRunner,
  type StreamOptions
} from '../client.js';
import type {MachineEvent} from '../types.js';


describe('CLIUpdateBarClient', () => {
  it('reads persisted history through the Swift CLI contract', async () => {
    const runner = new FakeRunner({
      exitCode: 0,
      stdout:
        '[{"schema_version":1,"event":"update_finished","id":"brew.gh","from":"2.74.0","to":"2.75.0","outcome":"updated","at":"2026-06-30T00:00:00Z"}]',
      stderr: ''
    });
    const client = new CLIUpdateBarClient(runner);

    const history = await client.history();

    expect(history).toEqual([
      {
        schema_version: 1,
        event: 'update_finished',
        id: 'brew.gh',
        from: '2.74.0',
        to: '2.75.0',
        outcome: 'updated',
        at: '2026-06-30T00:00:00Z'
      }
    ]);
    expect(runner.calls[0]).toEqual(['history', '--json']);
  });

  it('rejects persisted history with an invalid schema or timestamp', async () => {
    const runner = new FakeRunner({
      exitCode: 0,
      stdout:
        '[{"schema_version":2,"event":"check_finished","outdated":1,"at":"June 30, 2026"}]',
      stderr: ''
    });
    const client = new CLIUpdateBarClient(runner);

    await expect(client.history()).rejects.toThrow('unexpected history result format from updatebar');
  });

  it('reads status JSON through the Swift CLI contract', async () => {
    const runner = new FakeRunner({
      exitCode: 10,
      stdout:
        '{"generated_at":"2026-06-30T00:00:00Z","summary":{"total":1,"outdated":1,"errors":0},"items":[]}',
      stderr: ''
    });
    const client = new CLIUpdateBarClient(runner);

    const status = await client.status();

    expect(status.summary.outdated).toBe(1);
    expect(status.summary.untrusted).toBe(0);
    expect(status.summary.pinned).toBe(0);
    expect(status.summary.disabled).toBe(0);
    expect(status.summary.checking).toBe(0);
    expect(status.summary.differs).toBe(0);
    expect(runner.calls[0]).toEqual(['status', '--json', '--exit-zero-on-outdated']);
  });

  it('streams update events through the Swift CLI contract', async () => {
    const runner = new FakeRunner({exitCode: 0, stdout: '', stderr: ''});
    runner.events = [
      {event: 'started', operation: 'update', timestamp: '2026-06-30T00:00:00Z'},
      {event: 'finished', operation: 'update', timestamp: '2026-06-30T00:00:01Z'}
    ];
    const client = new CLIUpdateBarClient(runner);
    const events: string[] = [];

    await client.updateAll({onEvent: event => events.push(event.event)});

    expect(events).toEqual(['started', 'finished']);
    expect(runner.calls[0]).toEqual(['update', '--yes', '--json-stream']);
  });

  it('streams selected update events through the Swift CLI contract', async () => {
    const runner = new FakeRunner({exitCode: 0, stdout: '', stderr: ''});
    runner.events = [
      {event: 'started', operation: 'update', timestamp: '2026-06-30T00:00:00Z'},
      {
        event: 'item_finished',
        operation: 'update',
        timestamp: '2026-06-30T00:00:01Z',
        result: {id: 'brew.gh', name: 'gh', outcome: 'updated'}
      }
    ];
    const client = new CLIUpdateBarClient(runner);
    const events: string[] = [];

    await client.updateSelected(['brew.gh', 'npm.typescript'], {
      onEvent: event => events.push(event.event)
    });

    expect(events).toEqual(['started', 'item_finished']);
    expect(runner.calls[0]).toEqual([
      'update',
      'brew.gh',
      'npm.typescript',
      '--yes',
      '--json-stream'
    ]);
  });

  it('rejects empty selected updates before invoking the CLI', async () => {
    const runner = new FakeRunner({exitCode: 0, stdout: '', stderr: ''});
    const client = new CLIUpdateBarClient(runner);

    await expect(client.updateSelected([], {onEvent: () => {}})).rejects.toThrow(
      'select at least one update target'
    );

    expect(runner.calls).toEqual([]);
  });

  it('uses streamed failure event errors when update exits hard', async () => {
    const runner = new FakeRunner({exitCode: 1, stdout: '', stderr: ''});
    runner.events = [
      {
        event: 'failed',
        operation: 'update',
        timestamp: '2026-06-30T00:00:00Z',
        error: 'manifest lock timed out'
      }
    ];
    const client = new CLIUpdateBarClient(runner);
    const events: string[] = [];

    await expect(client.updateAll({onEvent: event => events.push(event.event)})).rejects.toThrow(
      'manifest lock timed out'
    );

    expect(events).toEqual(['failed']);
  });

  it('reads scan candidates through the Swift CLI contract', async () => {
    const runner = new FakeRunner({
      exitCode: 0,
      stdout:
        '{"candidates":[{"id":"brew.gh","name":"gh","detector":"brew","category":"cloud-devops","capability":"full","confidence":"high","installed_version":"2.74.0","source_ref":"gh","recipe":{}}],"errors":[]}',
      stderr: ''
    });
    const client = new CLIUpdateBarClient(runner);

    const report = await client.scan();

    expect(report.candidates[0]?.id).toBe('brew.gh');
    expect(runner.calls[0]).toEqual(['scan', '--json']);
  });

  it('reports unexpected scan JSON shape with command context', async () => {
    const runner = new FakeRunner({exitCode: 0, stdout: '{"ok":true}', stderr: ''});
    const client = new CLIUpdateBarClient(runner);

    await expect(client.scan()).rejects.toThrow('unexpected scan result format from updatebar');
  });

  it('reports unexpected scan candidate JSON shape with command context', async () => {
    const runner = new FakeRunner({
      exitCode: 0,
      stdout:
        '{"candidates":[{"id":"brew.gh","name":"gh","detector":"brew","category":"cloud-devops","capability":"maybe","confidence":"high"}],"errors":[]}',
      stderr: ''
    });
    const client = new CLIUpdateBarClient(runner);

    await expect(client.scan()).rejects.toThrow('unexpected scan result format from updatebar');
  });

  it('reports unexpected scan optional field JSON shape with command context', async () => {
    const runner = new FakeRunner({
      exitCode: 0,
      stdout:
        '{"candidates":[{"id":"brew.gh","name":"gh","detector":"brew","category":"cloud-devops","capability":"full","confidence":"high","installed_version":123,"recipe":{}}],"errors":[]}',
      stderr: ''
    });
    const client = new CLIUpdateBarClient(runner);

    await expect(client.scan()).rejects.toThrow('unexpected scan result format from updatebar');
  });

  it('passes cancellation to scan commands', async () => {
    const runner = new FakeRunner({
      exitCode: 0,
      stdout: '{"candidates":[],"errors":[]}',
      stderr: ''
    });
    const client = new CLIUpdateBarClient(runner);
    const controller = new AbortController();

    await client.scan({signal: controller.signal});

    expect(runner.runOptions[0]?.signal).toBe(controller.signal);
  });

  it('registers selected scan candidates through the Swift CLI contract', async () => {
    const runner = new FakeRunner({
      exitCode: 0,
      stdout: '{"ok":true,"added":["brew.gh"],"replaced":[],"skipped":[],"errors":[]}',
      stderr: ''
    });
    const client = new CLIUpdateBarClient(runner);

    const result = await client.initSelected(['brew.gh']);

    expect(result.added).toEqual(['brew.gh']);
    expect(runner.calls[0]).toEqual(['init', '--select', 'brew.gh', '--json']);
  });

  it('passes cancellation to init selection commands', async () => {
    const runner = new FakeRunner({
      exitCode: 0,
      stdout: '{"ok":true,"added":["brew.gh"],"replaced":[],"skipped":[],"errors":[]}',
      stderr: ''
    });
    const client = new CLIUpdateBarClient(runner);
    const controller = new AbortController();

    await client.initSelected(['brew.gh'], {signal: controller.signal});

    expect(runner.runOptions[0]?.signal).toBe(controller.signal);
  });

  it('rejects empty scan selections before invoking the CLI', async () => {
    const runner = new FakeRunner({
      exitCode: 0,
      stdout: '{"ok":true,"added":[],"replaced":[],"skipped":[],"errors":[]}',
      stderr: ''
    });
    const client = new CLIUpdateBarClient(runner);

    await expect(client.initSelected([])).rejects.toThrow('select at least one scan candidate');

    expect(runner.calls).toEqual([]);
  });

  it('reports unexpected init JSON shape with command context', async () => {
    const runner = new FakeRunner({exitCode: 0, stdout: '{"ok":true}', stderr: ''});
    const client = new CLIUpdateBarClient(runner);

    await expect(client.initSelected(['brew.gh'])).rejects.toThrow(
      'unexpected init result format from updatebar'
    );
  });

  it('reports unexpected init result item shape with command context', async () => {
    const runner = new FakeRunner({
      exitCode: 0,
      stdout: '{"ok":true,"added":[1],"replaced":[],"skipped":[],"errors":[]}',
      stderr: ''
    });
    const client = new CLIUpdateBarClient(runner);

    await expect(client.initSelected(['brew.gh'])).rejects.toThrow(
      'unexpected init result format from updatebar'
    );
  });

  it('passes cancellation to check commands', async () => {
    const runner = new FakeRunner({exitCode: 0, stdout: '[]', stderr: ''});
    const client = new CLIUpdateBarClient(runner);
    const controller = new AbortController();

    await client.checkNow({signal: controller.signal});

    expect(runner.runOptions[0]?.signal).toBe(controller.signal);
  });

  it('reports invalid status JSON with command context', async () => {
    const runner = new FakeRunner({exitCode: 0, stdout: 'not json', stderr: ''});
    const client = new CLIUpdateBarClient(runner);

    await expect(client.status()).rejects.toThrow('updatebar status returned invalid JSON');
  });

  it('reports unexpected status JSON shape with command context', async () => {
    const runner = new FakeRunner({exitCode: 0, stdout: '{"ok":true}', stderr: ''});
    const client = new CLIUpdateBarClient(runner);

    await expect(client.status()).rejects.toThrow('unexpected status result format from updatebar');
  });

  it('reports unexpected status item JSON shape with command context', async () => {
    const runner = new FakeRunner({
      exitCode: 0,
      stdout:
        '{"generated_at":"2026-06-30T00:00:00Z","summary":{"total":1,"outdated":0,"errors":0},"items":[{"id":"brew.gh","name":"gh","category":"cloud-devops","status":"mystery","pinned":false}]}',
      stderr: ''
    });
    const client = new CLIUpdateBarClient(runner);

    await expect(client.status()).rejects.toThrow('unexpected status result format from updatebar');
  });

  it('reports unexpected status optional field JSON shape with command context', async () => {
    const runner = new FakeRunner({
      exitCode: 0,
      stdout:
        '{"generated_at":"2026-06-30T00:00:00Z","summary":{"total":1,"outdated":0,"errors":0},"items":[{"id":"brew.gh","name":"gh","category":"cloud-devops","status":"ok","pinned":false,"current":123}]}',
      stderr: ''
    });
    const client = new CLIUpdateBarClient(runner);

    await expect(client.status()).rejects.toThrow('unexpected status result format from updatebar');
  });

  it('reports unexpected status timestamp JSON shape with command context', async () => {
    const runner = new FakeRunner({
      exitCode: 0,
      stdout:
        '{"generated_at":"June 30, 2026","summary":{"total":1,"outdated":0,"errors":0},"items":[{"id":"brew.gh","name":"gh","category":"cloud-devops","status":"ok","pinned":false}]}',
      stderr: ''
    });
    const client = new CLIUpdateBarClient(runner);

    await expect(client.status()).rejects.toThrow('unexpected status result format from updatebar');
  });

  it('reports unexpected status summary JSON shape with command context', async () => {
    const runner = new FakeRunner({
      exitCode: 0,
      stdout:
        '{"generated_at":"2026-06-30T00:00:00Z","summary":{"total":"1","outdated":0,"errors":0},"items":[]}',
      stderr: ''
    });
    const client = new CLIUpdateBarClient(runner);

    await expect(client.status()).rejects.toThrow('unexpected status result format from updatebar');
  });

  it('reports negative status summary counts with command context', async () => {
    const runner = new FakeRunner({
      exitCode: 0,
      stdout:
        '{"generated_at":"2026-06-30T00:00:00Z","summary":{"total":1,"outdated":-1,"errors":0},"items":[]}',
      stderr: ''
    });
    const client = new CLIUpdateBarClient(runner);

    await expect(client.status()).rejects.toThrow('unexpected status result format from updatebar');
  });

  it('summarizes differs check results from the Swift CLI contract', async () => {
    const runner = new FakeRunner({
      exitCode: 10,
      stdout:
        '[{"id":"brew.gh","name":"gh","current":"2.74.0","latest":"2.75.0","status":"differs","last_checked":"2026-06-30T00:00:00Z"}]',
      stderr: ''
    });
    const client = new CLIUpdateBarClient(runner);

    const report = await client.checkNow();

    expect(report.summary.total).toBe(1);
    expect(report.summary.outdated).toBe(0);
    expect(report.summary.differs).toBe(1);
  });

  it('reports unexpected check item JSON shape with command context', async () => {
    const runner = new FakeRunner({
      exitCode: 0,
      stdout: '[{"id":"brew.gh","name":"gh","status":"mystery"}]',
      stderr: ''
    });
    const client = new CLIUpdateBarClient(runner);

    await expect(client.checkNow()).rejects.toThrow('unexpected check result format from updatebar');
  });

  it('reports unexpected check optional field JSON shape with command context', async () => {
    const runner = new FakeRunner({
      exitCode: 0,
      stdout: '[{"id":"brew.gh","name":"gh","status":"ok","latest":123}]',
      stderr: ''
    });
    const client = new CLIUpdateBarClient(runner);

    await expect(client.checkNow()).rejects.toThrow('unexpected check result format from updatebar');
  });

  it('reports unexpected check timestamp JSON shape with command context', async () => {
    const runner = new FakeRunner({
      exitCode: 0,
      stdout:
        '[{"id":"brew.gh","name":"gh","status":"ok","last_checked":"June 30, 2026"}]',
      stderr: ''
    });
    const client = new CLIUpdateBarClient(runner);

    await expect(client.checkNow()).rejects.toThrow('unexpected check result format from updatebar');
  });

  it('surfaces JSON error payloads from failed commands', async () => {
    const runner = new FakeRunner({
      exitCode: 1,
      stdout: '{"ok":false,"added":[],"replaced":[],"skipped":[],"errors":["brew.gh: duplicate item"]}',
      stderr: ''
    });
    const client = new CLIUpdateBarClient(runner);

    await expect(client.initSelected(['brew.gh'])).rejects.toThrow('brew.gh: duplicate item');
  });

  it('prefers structured JSON errors over stderr on failed commands', async () => {
    const runner = new FakeRunner({
      exitCode: 1,
      stdout: '{"ok":false,"errors":["missing.key: unknown config key"]}',
      stderr: 'raw parser failure'
    });
    const client = new CLIUpdateBarClient(runner);

    await expect(client.initSelected(['brew.gh'])).rejects.toThrow(
      'missing.key: unknown config key'
    );
  });

  it('redacts structured JSON error payload secrets', async () => {
    const runner = new FakeRunner({
      exitCode: 1,
      stdout: '{"ok":false,"errors":["failed sk-or-v1-secret-value"]}',
      stderr: ''
    });
    const client = new CLIUpdateBarClient(runner);

    await expect(client.initSelected(['brew.gh'])).rejects.toThrow('[REDACTED]');
    await expect(client.initSelected(['brew.gh'])).rejects.not.toThrow('sk-or-v1-secret-value');
  });

  it('redacts stderr fallback secrets', async () => {
    const runner = new FakeRunner({
      exitCode: 1,
      stdout: '',
      stderr: 'failed sk-or-v1-secret-value'
    });
    const client = new CLIUpdateBarClient(runner);

    await expect(client.initSelected(['brew.gh'])).rejects.toThrow('[REDACTED]');
    await expect(client.initSelected(['brew.gh'])).rejects.not.toThrow('sk-or-v1-secret-value');
  });

  it('does not forward provider secrets to updatebar subprocesses', async () => {
    const root = await mkdtemp(path.join(os.tmpdir(), 'updatebar-tui-env-'));
    const bin = path.join(root, 'bin');
    await mkdir(bin, {recursive: true});
    const runner = new SubprocessRunner('/bin/sh');
    const originalSecret = process.env.OPENROUTER_API_KEY;
    const originalHome = process.env.UPDATEBAR_HOME;
    const originalPath = process.env.PATH;
    process.env.OPENROUTER_API_KEY = 'sk-or-v1-secret-value';
    process.env.UPDATEBAR_HOME = '/tmp/updatebar-tui-home';
    process.env.PATH = `.:${bin}`;

    try {
      const result = await runner.run([
        '-c',
        'printf "secret=${OPENROUTER_API_KEY:-missing}\\nhome=${UPDATEBAR_HOME:-missing}\\npath=${PATH:-missing}\\n"'
      ]);

      expect(result.stdout).toContain('secret=missing');
      expect(result.stdout).toContain('home=/tmp/updatebar-tui-home');
      expect(result.stdout).toContain(`path=${bin}`);
      expect(result.stdout).not.toContain('path=.:');
      expect(result.stdout).not.toContain('sk-or-v1-secret-value');
    } finally {
      restoreEnv('OPENROUTER_API_KEY', originalSecret);
      restoreEnv('UPDATEBAR_HOME', originalHome);
      restoreEnv('PATH', originalPath);
      await rm(root, {recursive: true, force: true});
    }
  });

  it('uses a system PATH when there are no absolute entries', async () => {
    const originalPath = process.env.PATH;
    try {
      process.env.PATH = '.:relative:';
      const result = await new SubprocessRunner('/bin/sh').run(['-c', 'printf "%s" "$PATH"']);
      expect(result.stdout).toBe('/usr/bin:/bin');
    } finally {
      restoreEnv('PATH', originalPath);
    }
  });

  it('cancels subprocesses with AbortSignal', async () => {
    const runner = new SubprocessRunner('/bin/sh');
    const controller = new AbortController();
    setTimeout(() => controller.abort(), 50);

    const result = await runner.run(['-c', 'sleep 5'], {signal: controller.signal});

    expect(result.exitCode).not.toBe(0);
  });

  it('does not launch subprocesses when AbortSignal is already aborted', async () => {
    const root = await mkdtemp(path.join(os.tmpdir(), 'updatebar-tui-aborted-'));
    const marker = path.join(root, 'started');
    const runner = new SubprocessRunner('/bin/sh');
    const controller = new AbortController();
    controller.abort();

    try {
      await expect(
        runner.run(['-c', `touch ${shellQuote(marker)}`], {signal: controller.signal})
      ).rejects.toThrow('updatebar command cancelled');
      await expect(pathExists(marker)).resolves.toBe(false);
    } finally {
      await rm(root, {recursive: true, force: true});
    }
  });

  it('removes abort listeners after subprocesses exit', async () => {
    const runner = new SubprocessRunner('/bin/sh');
    const controller = new AbortController();
    const signal = controller.signal;
    const originalAdd = signal.addEventListener.bind(signal);
    const originalRemove = signal.removeEventListener.bind(signal);
    let abortListenersAdded = 0;
    let abortListenersRemoved = 0;
    signal.addEventListener = ((type, listener, options) => {
      if (type === 'abort') abortListenersAdded += 1;
      return originalAdd(type, listener, options);
    }) as AbortSignal['addEventListener'];
    signal.removeEventListener = ((type, listener, options) => {
      if (type === 'abort') abortListenersRemoved += 1;
      return originalRemove(type, listener, options);
    }) as AbortSignal['removeEventListener'];

    const result = await runner.run(['-c', 'printf ok'], {signal});

    expect(result.exitCode).toBe(0);
    expect(abortListenersAdded).toBe(1);
    expect(abortListenersRemoved).toBe(1);
  });

  it('terminates streaming subprocesses when JSONL parsing fails', async () => {
    const root = await mkdtemp(path.join(os.tmpdir(), 'updatebar-tui-stream-'));
    const marker = path.join(root, 'marker');
    const runner = new SubprocessRunner('/bin/sh');

    try {
      await expect(
        runner.stream(['-c', `printf 'not-json\\n'; sleep 1; touch ${shellQuote(marker)}`], {
          onEvent: () => {}
        })
      ).rejects.toThrow('invalid JSONL event');
      await sleep(1200);
      await expect(pathExists(marker)).resolves.toBe(false);
    } finally {
      await rm(root, {recursive: true, force: true});
    }
  });
});

class FakeRunner implements CommandRunner {
  calls: string[][] = [];
  runOptions: Array<{signal?: AbortSignal} | undefined> = [];
  events: MachineEvent[] = [];

  constructor(private readonly result: {exitCode: number; stdout: string; stderr: string}) {}

  async run(args: string[], options?: {signal?: AbortSignal}) {
    this.calls.push(args);
    this.runOptions.push(options);
    return this.result;
  }

  async stream(args: string[], options: StreamOptions) {
    this.calls.push(args);
    for (const event of this.events as Array<Parameters<StreamOptions['onEvent']>[0]>) {
      options.onEvent(event);
    }
    return this.result;
  }
}

async function pathExists(candidate: string) {
  try {
    await stat(candidate);
    return true;
  } catch {
    return false;
  }
}

function shellQuote(value: string) {
  return `'${value.replaceAll("'", "'\\''")}'`;
}

function sleep(ms: number) {
  return new Promise(resolve => setTimeout(resolve, ms));
}

function restoreEnv(key: string, value: string | undefined) {
  if (value === undefined) {
    delete process.env[key];
  } else {
    process.env[key] = value;
  }
}
