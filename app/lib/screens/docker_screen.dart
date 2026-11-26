import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/models.dart';
import '../data/sentinel_provider.dart';
import '../theme.dart';
import '../widgets/bento_card.dart';
import 'hardware_screen.dart';

final _safeContainerNameRe = RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9_.-]{0,127}$');

String _shellSingleQuote(String s) => "'${s.replaceAll("'", "'\\''")}'";

class DockerHubScreen extends ConsumerStatefulWidget {
  const DockerHubScreen({super.key});

  @override
  ConsumerState<DockerHubScreen> createState() => _DockerHubScreenState();
}

class _DockerHubScreenState extends ConsumerState<DockerHubScreen> {
  int _section = 0; // 0 = Docker Containers, 1 = Hardware
  String? _busyContainer;

  Future<void> _runContainerAction(DockerContainer c, String action) async {
    if (!_safeContainerNameRe.hasMatch(c.name)) return;
    final st = ref.read(sentinelProvider);
    if (st.apiBaseUrl.isEmpty || st.apiToken.isEmpty || st.isOffline) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Server must be ONLINE and synced to control Docker')),
      );
      return;
    }

    if (action == 'stop') {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: AppTheme.cardSurface,
          title: Text('Stop ${c.name}?'),
          content: const Text('This container will be stopped on the server.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Stop', style: TextStyle(color: AppTheme.offlineRed)),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }

    setState(() => _busyContainer = c.name);
    try {
      final api = ref.read(apiClientProvider);
      final cmdId = await api.enqueueTerminalCommand(
        baseUrl: st.apiBaseUrl,
        token: st.apiToken,
        nodeId: st.nodeId,
        command: 'docker $action ${c.name}',
      );
      for (var i = 0; i < 20; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 800));
        if (!mounted) return;
        final res = await api.fetchTerminalCommand(
          baseUrl: st.apiBaseUrl,
          token: st.apiToken,
          commandId: cmdId,
        );
        final status = (res['status'] as String?) ?? 'PENDING';
        if (status == 'DONE' || status == 'FAILED' || status == 'TIMEOUT') {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  status == 'DONE'
                      ? 'docker $action ${c.name} succeeded'
                      : 'Failed: ${(res['output'] ?? status).toString()}',
                ),
              ),
            );
          }
          break;
        }
      }
      await ref.read(sentinelProvider.notifier).pingNow();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
      }
    } finally {
      if (mounted) setState(() => _busyContainer = null);
    }
  }

  void _openContainerTerminal(DockerContainer c, {String? initialHostCmd}) {
    if (!_safeContainerNameRe.hasMatch(c.name)) return;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _ContainerTerminalSheet(
        container: c,
        initialHostCmd: initialHostCmd,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_section == 1) {
      return Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: _SectionSwitch(
              selected: _section,
              runningCount: ref.watch(sentinelProvider).node.containers.where((c) => c.isRunning).length,
              onChanged: (v) => setState(() => _section = v),
            ),
          ),
          const Expanded(child: HardwareScreen()),
        ],
      );
    }

    final state = ref.watch(sentinelProvider);
    final ctrl = ref.read(sentinelProvider.notifier);
    final containers = state.node.containers;
    final running = containers.where((c) => c.isRunning).length;
    final stopped = containers.length - running;

    return RefreshIndicator(
      color: AppTheme.accentBlue,
      backgroundColor: AppTheme.cardSurface,
      onRefresh: ctrl.pingNow,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 108),
        children: [
          _SectionSwitch(
            selected: _section,
            runningCount: running,
            onChanged: (v) => setState(() => _section = v),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Docker Containers',
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                    Text(
                      'Live container health & per-container terminal',
                      style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                    ),
                  ],
                ),
              ),
              _CountPill(label: '$running Up', color: AppTheme.onlineGreen),
              const SizedBox(width: 6),
              _CountPill(label: '$stopped Off', color: stopped > 0 ? AppTheme.offlineRed : AppTheme.textMuted),
            ],
          ),
          const SizedBox(height: 14),
          if (containers.isEmpty)
            const BentoCard(
              child: Text(
                'No Docker containers detected yet. Pull to refresh once the updated server agent sends its next heartbeat.',
                style: TextStyle(fontSize: 13, color: AppTheme.textSecondary, height: 1.4),
              ),
            )
          else
            ...containers.map((c) {
              final isRunning = c.isRunning;
              final dotColor = isRunning
                  ? AppTheme.onlineGreen
                  : (c.state == 'restarting' || c.state == 'paused'
                      ? AppTheme.warningAmber
                      : AppTheme.offlineRed);
              final isBusy = _busyContainer == c.name;

              return Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: BentoCard(
                  borderColor: isRunning ? null : AppTheme.offlineRed.withValues(alpha: 0.4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 9,
                            height: 9,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: dotColor,
                              boxShadow: [BoxShadow(color: dotColor, blurRadius: 7)],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              c.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                color: AppTheme.textPrimary,
                              ),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: dotColor.withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(color: dotColor.withValues(alpha: 0.45)),
                            ),
                            child: Text(
                              c.state.toUpperCase(),
                              style: AppTheme.tabularStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: dotColor,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        c.image,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTheme.monoStyle(fontSize: 11.5, color: AppTheme.accentBlue),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        c.status,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
                      ),
                      if (c.ports.isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Text(
                          c.ports,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTheme.monoStyle(fontSize: 10.5, color: AppTheme.textMuted),
                        ),
                      ],
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          if (isRunning)
                            _CardActionBtn(
                              icon: Icons.terminal_rounded,
                              label: 'Terminal',
                              color: AppTheme.accentBlue,
                              onTap: isBusy ? null : () => _openContainerTerminal(c),
                            ),
                          _CardActionBtn(
                            icon: Icons.article_outlined,
                            label: 'Logs',
                            color: AppTheme.textPrimary,
                            onTap: isBusy
                                ? null
                                : () => _openContainerTerminal(
                                      c,
                                      initialHostCmd: 'docker logs --tail 40 ${c.name}',
                                    ),
                          ),
                          if (isRunning) ...[
                            _CardActionBtn(
                              icon: Icons.refresh_rounded,
                              label: isBusy ? '...' : 'Restart',
                              color: AppTheme.warningAmber,
                              onTap: isBusy ? null : () => _runContainerAction(c, 'restart'),
                            ),
                            _CardActionBtn(
                              icon: Icons.stop_rounded,
                              label: 'Stop',
                              color: AppTheme.offlineRed,
                              onTap: isBusy ? null : () => _runContainerAction(c, 'stop'),
                            ),
                          ] else
                            _CardActionBtn(
                              icon: Icons.play_arrow_rounded,
                              label: isBusy ? '...' : 'Start',
                              color: AppTheme.onlineGreen,
                              onTap: isBusy ? null : () => _runContainerAction(c, 'start'),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            }),
        ],
      ),
    );
  }
}

class _SectionSwitch extends StatelessWidget {
  final int selected;
  final int runningCount;
  final ValueChanged<int> onChanged;

  const _SectionSwitch({
    required this.selected,
    required this.runningCount,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: AppTheme.cardSurface.withValues(alpha: 0.78),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.cardBorder),
      ),
      child: Row(
        children: [
          _TabBtn(
            label: 'Docker ($runningCount)',
            active: selected == 0,
            onTap: () => onChanged(0),
          ),
          _TabBtn(
            label: 'Hardware & SMART',
            active: selected == 1,
            onTap: () => onChanged(1),
          ),
        ],
      ),
    );
  }
}

class _TabBtn extends StatelessWidget {
  final String label;
  final bool active;
  final VoidCallback onTap;

  const _TabBtn({required this.label, required this.active, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: active ? AppTheme.accentCobalt.withValues(alpha: 0.25) : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            border: active ? Border.all(color: AppTheme.accentBlue.withValues(alpha: 0.45)) : null,
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: active ? FontWeight.w700 : FontWeight.w500,
              color: active ? AppTheme.textPrimary : AppTheme.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}

class _CountPill extends StatelessWidget {
  final String label;
  final Color color;

  const _CountPill({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Text(
        label,
        style: AppTheme.tabularStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: color),
      ),
    );
  }
}

class _CardActionBtn extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback? onTap;

  const _CardActionBtn({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: color.withValues(alpha: 0.35)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: color),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: color),
            ),
          ],
        ),
      ),
    );
  }
}

class _ContainerTerminalSheet extends ConsumerStatefulWidget {
  final DockerContainer container;
  final String? initialHostCmd;

  const _ContainerTerminalSheet({
    required this.container,
    this.initialHostCmd,
  });

  @override
  ConsumerState<_ContainerTerminalSheet> createState() => _ContainerTerminalSheetState();
}

class _ContainerTerminalSheetState extends ConsumerState<_ContainerTerminalSheet> {
  static const _containerChips = [
    (label: 'ls -la', cmd: 'ls -la'),
    (label: 'ps aux', cmd: 'ps aux || ps'),
    (label: 'env', cmd: 'env'),
    (label: 'whoami', cmd: 'whoami && pwd'),
  ];
  static final _ansiRe = RegExp(r'\x1B\[[0-9;?]*[a-zA-Z]|\x1B\([A-Z0-9]|\x1B\][^\x07\x1B]*(\x07|\x1B\\)');

  final _inputCtrl = TextEditingController();
  final _scrollCtrl = ScrollController();
  final List<({String prompt, String output, bool isError, bool running})> _lines = [];
  bool _running = false;

  @override
  void initState() {
    super.initState();
    if (widget.initialHostCmd != null) {
      Future.microtask(() => _exec(widget.initialHostCmd!, hostDirect: true));
    }
  }

  @override
  void dispose() {
    _inputCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  Future<void> _exec(String raw, {bool hostDirect = false}) async {
    final trimmed = raw.trim();
    if (trimmed.isEmpty || _running) return;
    final st = ref.read(sentinelProvider);
    if (st.apiBaseUrl.isEmpty || st.apiToken.isEmpty || st.isOffline) return;

    _inputCtrl.clear();
    final actualCmd = hostDirect
        ? trimmed
        : 'docker exec ${widget.container.name} sh -c ${_shellSingleQuote(trimmed)}';

    final idx = _lines.length;
    setState(() {
      _running = true;
      _lines.add((prompt: trimmed, output: '', isError: false, running: true));
    });

    try {
      final api = ref.read(apiClientProvider);
      final cmdId = await api.enqueueTerminalCommand(
        baseUrl: st.apiBaseUrl,
        token: st.apiToken,
        nodeId: st.nodeId,
        command: actualCmd,
      );

      Map<String, dynamic>? result;
      for (var i = 0; i < 25; i++) {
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
      final out = ((result?['output'] as String?) ?? '[timed out]').replaceAll(_ansiRe, '');
      final failed = (result?['status'] as String?) != 'DONE';
      setState(() {
        _lines[idx] = (prompt: trimmed, output: out, isError: failed, running: false);
        _running = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _lines[idx] = (prompt: trimmed, output: e.toString(), isError: true, running: false);
        _running = false;
      });
    }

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

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: DraggableScrollableSheet(
        initialChildSize: 0.78,
        minChildSize: 0.5,
        maxChildSize: 0.94,
        builder: (context, _) {
          return ClipRRect(
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
              child: Container(
                decoration: BoxDecoration(
                  color: const Color(0xFF0A0D18).withValues(alpha: 0.96),
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
                ),
                child: Column(
                  children: [
                    const SizedBox(height: 10),
                    Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.2),
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(
                              color: const Color(0xFF72A0F5),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              'docker://${widget.container.name}',
                              style: AppTheme.monoStyle(fontSize: 11, color: Colors.white),
                            ),
                          ),
                          const Spacer(),
                          IconButton(
                            icon: const Icon(Icons.close_rounded, color: AppTheme.textSecondary),
                            onPressed: () => Navigator.pop(context),
                          ),
                        ],
                      ),
                    ),
                    if (widget.container.isRunning)
                      SizedBox(
                        height: 36,
                        child: ListView.separated(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          scrollDirection: Axis.horizontal,
                          itemCount: _containerChips.length,
                          separatorBuilder: (_, _) => const SizedBox(width: 8),
                          itemBuilder: (_, i) {
                            final chip = _containerChips[i];
                            return ActionChip(
                              label: Text(
                                chip.label,
                                style: AppTheme.monoStyle(fontSize: 11, color: AppTheme.textPrimary),
                              ),
                              visualDensity: VisualDensity.compact,
                              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              backgroundColor: AppTheme.cardSurface,
                              side: const BorderSide(color: AppTheme.cardBorder),
                              onPressed: _running ? null : () => _exec(chip.cmd),
                            );
                          },
                        ),
                      ),
                    const SizedBox(height: 8),
                    Expanded(
                      child: ListView.builder(
                        controller: _scrollCtrl,
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                        itemCount: _lines.length,
                        itemBuilder: (_, i) {
                          final line = _lines[i];
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '❯ ${line.prompt}',
                                  style: AppTheme.monoStyle(fontSize: 12, color: AppTheme.onlineGreen),
                                ),
                                const SizedBox(height: 4),
                                if (line.running)
                                  Text(
                                    'Running inside ${widget.container.name}...',
                                    style: AppTheme.monoStyle(fontSize: 11.5, color: AppTheme.textMuted),
                                  )
                                else
                                  GestureDetector(
                                    onLongPress: () {
                                      Clipboard.setData(ClipboardData(text: line.output));
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        const SnackBar(content: Text('Output copied')),
                                      );
                                    },
                                    child: SelectableText(
                                      line.output.isEmpty ? '(no output)' : line.output,
                                      style: AppTheme.monoStyle(
                                        fontSize: 11.5,
                                        color: line.isError
                                            ? const Color(0xFFFCA5A5)
                                            : const Color(0xFFCBD5E1),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                    if (widget.container.isRunning)
                      Container(
                        padding: const EdgeInsets.fromLTRB(14, 8, 8, 12),
                        decoration: BoxDecoration(
                          color: const Color(0xFF0E1322),
                          border: Border(
                            top: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
                          ),
                        ),
                        child: Row(
                          children: [
                            Text('❯', style: AppTheme.monoStyle(fontSize: 15, color: AppTheme.onlineGreen)),
                            const SizedBox(width: 8),
                            Expanded(
                              child: TextField(
                                controller: _inputCtrl,
                                enabled: !_running,
                                style: AppTheme.monoStyle(fontSize: 13, color: AppTheme.textPrimary),
                                textInputAction: TextInputAction.send,
                                onSubmitted: _exec,
                                decoration: InputDecoration(
                                  isDense: true,
                                  border: InputBorder.none,
                                  hintText: 'exec in ${widget.container.name}...',
                                  hintStyle: AppTheme.monoStyle(fontSize: 12, color: AppTheme.textMuted),
                                ),
                              ),
                            ),
                            IconButton(
                              onPressed: _running ? null : () => _exec(_inputCtrl.text),
                              icon: Icon(
                                Icons.send_rounded,
                                size: 18,
                                color: _running ? AppTheme.textMuted : AppTheme.accentBlue,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
