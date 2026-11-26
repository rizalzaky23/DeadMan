import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/sentinel_provider.dart';
import '../theme.dart';

class _TerminalEntry {
  final String command;
  final String cwd;
  final String timestamp;
  final String status; // RUNNING | DONE | FAILED | TIMEOUT
  final int? exitCode;
  final String output;

  const _TerminalEntry({
    required this.command,
    required this.cwd,
    required this.timestamp,
    required this.status,
    this.exitCode,
    this.output = '',
  });

  _TerminalEntry copyWith({
    String? cwd,
    String? status,
    int? exitCode,
    String? output,
  }) {
    return _TerminalEntry(
      command: command,
      cwd: cwd ?? this.cwd,
      timestamp: timestamp,
      status: status ?? this.status,
      exitCode: exitCode ?? this.exitCode,
      output: output ?? this.output,
    );
  }
}

class TerminalScreen extends ConsumerStatefulWidget {
  const TerminalScreen({super.key});

  @override
  ConsumerState<TerminalScreen> createState() => _TerminalScreenState();
}

class _TerminalScreenState extends ConsumerState<TerminalScreen> {
  static const _quickCommands = [
    (label: 'uptime', cmd: 'uptime'),
    (label: 'free -h', cmd: 'free -h'),
    (label: 'df -h', cmd: 'df -h /'),
    (label: 'ls -la', cmd: 'ls -la'),
    (label: 'docker ps', cmd: 'docker ps -a --format "table {{.Names}}\\t{{.Status}}"'),
    (label: 'logs', cmd: 'journalctl -n 15 --no-pager'),
  ];
  static final _ansiRe = RegExp(r'\x1B\[[0-9;?]*[a-zA-Z]|\x1B\([A-Z0-9]|\x1B\][^\x07\x1B]*(\x07|\x1B\\)');

  final _inputCtrl = TextEditingController();
  final _scrollCtrl = ScrollController();
  final List<_TerminalEntry> _entries = [];

  String _cwd = '~';
  bool _isRunning = false;

  @override
  void dispose() {
    _inputCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  Future<void> _runCommand(String raw) async {
    final cmd = raw.trim();
    if (cmd.isEmpty || _isRunning) return;

    if (cmd == 'clear') {
      setState(() => _entries.clear());
      _inputCtrl.clear();
      return;
    }

    final st = ref.read(sentinelProvider);
    if (st.apiBaseUrl.isEmpty || st.apiToken.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Configure Cloud Watchdog URL & Token in Settings first')),
      );
      return;
    }
    if (st.isOffline) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Server is OFFLINE — terminal commands unavailable')),
      );
      return;
    }

    _inputCtrl.clear();
    final idx = _entries.length;
    setState(() {
      _isRunning = true;
      _entries.add(_TerminalEntry(
        command: cmd,
        cwd: _cwd,
        timestamp: _clockNow(),
        status: 'RUNNING',
      ));
    });
    _scrollToBottom();

    try {
      final api = ref.read(apiClientProvider);
      final cmdId = await api.enqueueTerminalCommand(
        baseUrl: st.apiBaseUrl,
        token: st.apiToken,
        nodeId: st.nodeId,
        command: cmd,
      );

      // Poll up to 22s (agent polls every 1.5s-5s and times out commands at 15s).
      Map<String, dynamic>? result;
      for (var attempt = 0; attempt < 28; attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 800));
        if (!mounted) return;
        final res = await api.fetchTerminalCommand(
          baseUrl: st.apiBaseUrl,
          token: st.apiToken,
          commandId: cmdId,
        );
        final status = (res['status'] as String?) ?? 'PENDING';
        if (status == 'DONE' || status == 'FAILED' || status == 'TIMEOUT') {
          result = res;
          break;
        }
      }

      if (!mounted) return;
      if (result == null) {
        setState(() {
          _entries[idx] = _entries[idx].copyWith(
            status: 'TIMEOUT',
            exitCode: 124,
            output: '[no response from server agent within 22s]',
          );
          _isRunning = false;
        });
      } else {
        final newCwd = _shortenCwd((result['cwd'] as String?) ?? _cwd);
        setState(() {
          _cwd = newCwd;
          _entries[idx] = _entries[idx].copyWith(
            cwd: newCwd,
            status: (result!['status'] as String?) ?? 'DONE',
            exitCode: (result['exit_code'] as num?)?.toInt() ?? 0,
            output: ((result['output'] as String?) ?? '').replaceAll(_ansiRe, ''),
          );
          _isRunning = false;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _entries[idx] = _entries[idx].copyWith(
          status: 'FAILED',
          exitCode: 1,
          output: e.toString(),
        );
        _isRunning = false;
      });
    }
    _scrollToBottom();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollCtrl.hasClients) {
        _scrollCtrl.animateTo(
          _scrollCtrl.position.maxScrollExtent,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
        );
      }
    });
  }

  static String _shortenCwd(String raw) {
    if (raw.isEmpty) return '~';
    if (raw == '/home/rizal') return '~';
    if (raw.startsWith('/home/rizal/')) {
      return '~/${raw.substring('/home/rizal/'.length)}';
    }
    return raw;
  }

  static String _clockNow() {
    final now = DateTime.now();
    return '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(sentinelProvider);
    final node = state.node;
    final canExec = !state.isOffline && state.apiBaseUrl.isNotEmpty && state.apiToken.isNotEmpty;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        14,
        12,
        14,
        MediaQuery.viewInsetsOf(context).bottom > 0 ? 12 : 96,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Server Terminal',
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                    Text(
                      '${node.hostname} (${state.nodeId}) • outbound-only relay',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Clear terminal',
                onPressed: _entries.isEmpty ? null : () => setState(() => _entries.clear()),
                icon: const Icon(Icons.delete_sweep_rounded, color: AppTheme.textSecondary),
              ),
            ],
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 36,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: _quickCommands.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, i) {
                final q = _quickCommands[i];
                return ActionChip(
                  label: Text(
                    q.label,
                    style: AppTheme.monoStyle(fontSize: 11, color: AppTheme.textPrimary),
                  ),
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  backgroundColor: AppTheme.cardSurface.withValues(alpha: 0.85),
                  side: const BorderSide(color: AppTheme.cardBorder),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  onPressed: _isRunning ? null : () => _runCommand(q.cmd),
                );
              },
            ),
          ),
          const SizedBox(height: 10),
          Expanded(
            child: Container(
              width: double.infinity,
              decoration: BoxDecoration(
                color: const Color(0xFF0A0D18),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFF312E81).withValues(alpha: 0.25),
                    blurRadius: 18,
                    offset: const Offset(-4, 0),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(17),
                child: Row(
                  children: [
                    // Subtle indigo left edge bar inspired by user's Powerlevel10k terminal screenshot.
                    Container(
                      width: 3.5,
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Color(0xFF4F46E5), Color(0xFF1D4ED8), Color(0xFF312E81)],
                        ),
                      ),
                    ),
                    Expanded(
                      child: Column(
                        children: [
                          Expanded(
                            child: ListView(
                              controller: _scrollCtrl,
                              padding: const EdgeInsets.all(14),
                              children: [
                                if (_entries.isEmpty) ...[
                                  _PowerlinePrompt(
                                    host: node.hostname,
                                    cwd: _cwd,
                                    badge: state.isOffline ? 'OFFLINE' : 'rizal',
                                    badgeError: state.isOffline,
                                    time: _clockNow(),
                                  ),
                                  const SizedBox(height: 6),
                                  Row(
                                    children: [
                                      Text(
                                        '❯ ',
                                        style: AppTheme.monoStyle(
                                          fontSize: 14,
                                          color: AppTheme.onlineGreen,
                                        ),
                                      ),
                                      Container(
                                        width: 8,
                                        height: 16,
                                        color: Colors.white.withValues(alpha: 0.45),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          canExec
                                              ? 'Ready — type a command or tap a chip above'
                                              : 'Connect Cloud API in Settings to run commands',
                                          style: AppTheme.monoStyle(
                                            fontSize: 11.5,
                                            color: AppTheme.textMuted,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                                for (final entry in _entries) ...[
                                  _PowerlinePrompt(
                                    host: node.hostname,
                                    cwd: entry.cwd,
                                    badge: entry.status == 'RUNNING'
                                        ? 'running'
                                        : 'exit ${entry.exitCode ?? 0}',
                                    badgeError: entry.status == 'FAILED' || entry.status == 'TIMEOUT',
                                    time: entry.timestamp,
                                  ),
                                  const SizedBox(height: 4),
                                  Row(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        '❯ ',
                                        style: AppTheme.monoStyle(
                                          fontSize: 13.5,
                                          color: AppTheme.onlineGreen,
                                        ),
                                      ),
                                      Expanded(
                                        child: SelectableText(
                                          entry.command,
                                          style: AppTheme.monoStyle(
                                            fontSize: 12.5,
                                            color: AppTheme.textPrimary,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  if (entry.status == 'RUNNING')
                                    Padding(
                                      padding: const EdgeInsets.only(top: 6, bottom: 12),
                                      child: Row(
                                        children: [
                                          const SizedBox(
                                            width: 12,
                                            height: 12,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 1.8,
                                              color: AppTheme.accentBlue,
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Text(
                                            'Executing on ${node.hostname}...',
                                            style: AppTheme.monoStyle(
                                              fontSize: 11.5,
                                              color: AppTheme.textMuted,
                                            ),
                                          ),
                                        ],
                                      ),
                                    )
                                  else ...[
                                    if (entry.output.isNotEmpty)
                                      GestureDetector(
                                        onLongPress: () {
                                          Clipboard.setData(ClipboardData(text: entry.output));
                                          ScaffoldMessenger.of(context).showSnackBar(
                                            const SnackBar(content: Text('Output copied')),
                                          );
                                        },
                                        child: Padding(
                                          padding: const EdgeInsets.only(top: 6, bottom: 14),
                                          child: SelectableText(
                                            entry.output,
                                            style: AppTheme.monoStyle(
                                              fontSize: 11.5,
                                              color: entry.status == 'DONE'
                                                  ? const Color(0xFFCBD5E1)
                                                  : const Color(0xFFFCA5A5),
                                            ),
                                          ),
                                        ),
                                      )
                                    else
                                      const SizedBox(height: 12),
                                  ],
                                ],
                              ],
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
                            decoration: BoxDecoration(
                              color: const Color(0xFF0E1322),
                              border: Border(
                                top: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
                              ),
                            ),
                            child: Row(
                              children: [
                                Text(
                                  '❯',
                                  style: AppTheme.monoStyle(
                                    fontSize: 15,
                                    color: AppTheme.onlineGreen,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: TextField(
                                    controller: _inputCtrl,
                                    enabled: !_isRunning,
                                    style: AppTheme.monoStyle(
                                      fontSize: 13,
                                      color: AppTheme.textPrimary,
                                    ),
                                    textInputAction: TextInputAction.send,
                                    onSubmitted: _runCommand,
                                    decoration: InputDecoration(
                                      isDense: true,
                                      border: InputBorder.none,
                                      hintText: 'Run command on ${node.hostname}...',
                                      hintStyle: AppTheme.monoStyle(
                                        fontSize: 12,
                                        color: AppTheme.textMuted,
                                      ),
                                    ),
                                  ),
                                ),
                                IconButton(
                                  tooltip: 'Execute command',
                                  onPressed: _isRunning ? null : () => _runCommand(_inputCtrl.text),
                                  icon: Icon(
                                    Icons.send_rounded,
                                    size: 18,
                                    color: _isRunning ? AppTheme.textMuted : AppTheme.accentBlue,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PowerlinePrompt extends StatelessWidget {
  final String host;
  final String cwd;
  final String badge;
  final bool badgeError;
  final String time;

  const _PowerlinePrompt({
    required this.host,
    required this.cwd,
    required this.badge,
    required this.badgeError,
    required this.time,
  });

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 4,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        // Segment 1: Host icon pill (light lavender-slate)
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: const Color(0xFFC4CCE6),
            borderRadius: BorderRadius.circular(999),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.terminal_rounded, size: 12, color: Color(0xFF0F172A)),
              const SizedBox(width: 4),
              Text(
                host.length > 14 ? host.substring(0, 14) : host,
                style: AppTheme.monoStyle(fontSize: 10.5, color: const Color(0xFF0F172A)),
              ),
            ],
          ),
        ),
        // Segment 2: Working directory pill (periwinkle blue)
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
          decoration: BoxDecoration(
            color: const Color(0xFF72A0F5),
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            cwd,
            style: AppTheme.monoStyle(fontSize: 10.5, color: Colors.white),
          ),
        ),
        // Segment 3: Status / runtime pill (dark slate + soft blue/red)
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: const Color(0xFF1D2438),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
          ),
          child: Text(
            badge,
            style: AppTheme.monoStyle(
              fontSize: 10.5,
              color: badgeError ? AppTheme.offlineRed : const Color(0xFF7AA2F7),
            ),
          ),
        ),
        // Segment 4: Clock pill
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: const Color(0xFF141929),
            borderRadius: BorderRadius.circular(999),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.schedule_rounded, size: 11, color: AppTheme.textSecondary),
              const SizedBox(width: 4),
              Text(
                time,
                style: AppTheme.monoStyle(fontSize: 10.5, color: AppTheme.textSecondary),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
