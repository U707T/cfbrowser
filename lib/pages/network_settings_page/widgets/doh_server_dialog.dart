import 'package:flutter/material.dart';

import '../../../l10n/s.dart';
import '../../../services/network/doh/doh_server_rules.dart';
import '../../../services/network/doh/network_settings_service.dart';
import '../../../utils/dialog_utils.dart';

/// 添加/编辑自定义 DoH 服务器的表单对话框。
///
/// 校验失败时把原因写在对应输入框下方，不再用一闪而过的 Toast 盖在对话框
/// 后面；控制器由 State 持有，随路由销毁一起释放。
class DohServerDialog extends StatefulWidget {
  const DohServerDialog({
    super.key,
    this.editing,
    this.existingUrls = const [],
  });

  final DohServer? editing;
  final List<String> existingUrls;

  @override
  State<DohServerDialog> createState() => _DohServerDialogState();
}

class _DohServerDialogState extends State<DohServerDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late final TextEditingController _urlController;
  late final TextEditingController _bootstrapController;
  bool _submitted = false;

  @override
  void initState() {
    super.initState();
    final editing = widget.editing;
    _nameController = TextEditingController(text: editing?.name ?? '');
    _urlController = TextEditingController(text: editing?.url ?? '');
    _bootstrapController = TextEditingController(
      text: editing?.bootstrapIps.join(', ') ?? '',
    );
  }

  @override
  void dispose() {
    _nameController.dispose();
    _urlController.dispose();
    _bootstrapController.dispose();
    super.dispose();
  }

  String _issueText(AppLocalizations l10n, DohValidationIssue issue) {
    return switch (issue) {
      DohValidationIssue.required => l10n.dohDetail_fieldRequired,
      DohValidationIssue.urlMustHttps => l10n.dohDetail_urlMustHttps,
      DohValidationIssue.urlInvalid => l10n.dohDetail_urlInvalid,
      DohValidationIssue.urlDuplicate => l10n.dohDetail_duplicateServer,
      DohValidationIssue.ipInvalid => l10n.dohDetail_invalidIp,
    };
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) {
      if (!_submitted) setState(() => _submitted = true);
      return;
    }
    final bootstrap = parseDohBootstrapIps(_bootstrapController.text);
    Navigator.pop(
      context,
      DohServer(
        name: _nameController.text.trim(),
        url: canonicalDohServerUrl(_urlController.text),
        bootstrapIps: bootstrap.ips,
        isCustom: true,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final editing = widget.editing != null;
    return AlertDialog(
      title: Text(
        editing ? l10n.dohDetail_editServer : l10n.dohDetail_addServer,
      ),
      content: SingleChildScrollView(
        child: Form(
          key: _formKey,
          autovalidateMode: _submitted
              ? AutovalidateMode.onUserInteraction
              : AutovalidateMode.disabled,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: _nameController,
                autofocus: !editing,
                decoration: InputDecoration(
                  labelText: l10n.common_name,
                  hintText: l10n.dohDetail_exampleDns,
                ),
                textInputAction: TextInputAction.next,
                validator: (value) {
                  if ((value ?? '').trim().isEmpty) {
                    return l10n.dohDetail_fieldRequired;
                  }
                  return null;
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _urlController,
                decoration: InputDecoration(
                  labelText: l10n.dohDetail_dohAddress,
                  hintText: 'https://dns.example.com/dns-query',
                ),
                keyboardType: TextInputType.url,
                autocorrect: false,
                enableSuggestions: false,
                textInputAction: TextInputAction.next,
                validator: (value) {
                  final issue = validateDohServerUrl(
                    value ?? '',
                    existingUrls: widget.existingUrls,
                    editingUrl: widget.editing?.url,
                  );
                  return issue == null ? null : _issueText(l10n, issue);
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _bootstrapController,
                decoration: InputDecoration(
                  labelText: l10n.dohDetail_bootstrapIpOptional,
                  hintText: l10n.dohDetail_bootstrapIpHint,
                  helperText: l10n.dohDetail_bootstrapIpHelper,
                  helperMaxLines: 2,
                ),
                keyboardType: TextInputType.text,
                textInputAction: TextInputAction.done,
                onFieldSubmitted: (_) => _submit(),
                validator: (value) {
                  final invalid = parseDohBootstrapIps(value ?? '').invalid;
                  if (invalid.isEmpty) return null;
                  return l10n.dohDetail_invalidBootstrapIps(invalid.join(', '));
                },
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.common_cancel),
        ),
        FilledButton(
          onPressed: _submit,
          child: Text(editing ? l10n.common_save : l10n.common_add),
        ),
      ],
    );
  }
}

/// 「服务端 IP」对话框。返回空串表示清除，null 表示取消。
class DohServerIpDialog extends StatefulWidget {
  const DohServerIpDialog({super.key, this.currentIp});

  final String? currentIp;

  @override
  State<DohServerIpDialog> createState() => _DohServerIpDialogState();
}

class _DohServerIpDialogState extends State<DohServerIpDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _controller;
  bool _submitted = false;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.currentIp ?? '');
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) {
      if (!_submitted) setState(() => _submitted = true);
      return;
    }
    Navigator.pop(context, _controller.text.trim());
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      title: Text(l10n.dohDetail_serverIp),
      content: Form(
        key: _formKey,
        autovalidateMode: _submitted
            ? AutovalidateMode.onUserInteraction
            : AutovalidateMode.disabled,
        child: TextFormField(
          controller: _controller,
          autofocus: true,
          decoration: InputDecoration(
            hintText: l10n.dohDetail_serverIpHint,
            labelText: l10n.dohDetail_ipAddress,
          ),
          keyboardType: TextInputType.text,
          autocorrect: false,
          enableSuggestions: false,
          textInputAction: TextInputAction.done,
          onFieldSubmitted: (_) => _submit(),
          validator: (value) {
            final issue = validateDohIp(value ?? '');
            return issue == null ? null : l10n.dohDetail_invalidIp;
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.common_cancel),
        ),
        if (widget.currentIp != null && widget.currentIp!.isNotEmpty)
          TextButton(
            onPressed: () => Navigator.pop(context, ''),
            child: Text(l10n.common_clear),
          ),
        FilledButton(onPressed: _submit, child: Text(l10n.common_confirm)),
      ],
    );
  }
}

Future<DohServer?> showDohServerDialog(
  BuildContext context, {
  DohServer? editing,
  required List<String> existingUrls,
}) {
  return showAppDialog<DohServer>(
    context: context,
    builder: (_) =>
        DohServerDialog(editing: editing, existingUrls: existingUrls),
  );
}

Future<String?> showDohServerIpDialog(
  BuildContext context, {
  String? currentIp,
}) {
  return showAppDialog<String>(
    context: context,
    builder: (_) => DohServerIpDialog(currentIp: currentIp),
  );
}
