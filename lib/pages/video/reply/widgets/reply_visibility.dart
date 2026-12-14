import 'package:PiliPlus/grpc/bilibili/main/community/reply/v1.pb.dart'
    show ReplyInfo;
import 'package:PiliPlus/services/ai_filter.dart';
import 'package:PiliPlus/utils/reply_author_filter.dart';
import 'package:flutter/widgets.dart';

// Keep the server list and its indices intact: provisional matches can reappear.
class ReplyVisibility extends StatelessWidget {
  const ReplyVisibility({super.key, required this.reply, required this.child});
  final ReplyInfo reply;
  final Widget child;
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: AiFilter.comments,
    child: child,
    builder: (context, enabled, child) {
      if (!enabled) return child!;
      final mid = ReplyAuthorFilter.authorId(reply);
      return _CheckedReply(
        key: ValueKey((mid, reply.id)),
        reply: reply,
        mid: mid,
        child: child!,
      );
    },
  );
}

class _CheckedReply extends StatefulWidget {
  const _CheckedReply({
    super.key,
    required this.reply,
    required this.mid,
    required this.child,
  });
  final ReplyInfo reply;
  final int mid;
  final Widget child;
  @override
  State<_CheckedReply> createState() => _CheckedReplyState();
}

class _CheckedReplyState extends State<_CheckedReply> {
  bool? _marked;
  @override
  void initState() {
    super.initState();
    _marked = AiFilter.cachedAccount(widget.mid);
    if (_marked == true) return;
    if (_marked == null || ReplyAuthorFilter.hasAuthorFilter) {
      if (!ReplyAuthorFilter.quickMatch(widget.reply)) {
        final year = ReplyAuthorFilter.prepareRegistrationYears([
          widget.reply,
        ], preview: true);
        year?.then((_) {
          if (mounted && ReplyAuthorFilter.quickMatch(widget.reply))
            setState(() {});
        });
      }
    }
    if (_marked == null) {
      AiFilter.checkAccount(widget.mid).then((marked) {
        if (mounted) setState(() => _marked = marked);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final hidden = ReplyAuthorFilter.hideDuringCheck(
      widget.reply,
      marked: _marked,
    );
    return hidden ? const SizedBox.shrink() : widget.child;
  }
}
