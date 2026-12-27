/// The part of the copy that the phone wrote.
part of 'working_copy.dart';

/// What the phone adds to a [WorkingCopy].
extension PhoneCopy on WorkingCopy {
  /// A local id that no proposal of the phone had yet.
  int get nextNumber => min(_lowest, 0) - 1;

  PhoneItem? _item(int number) {
    if (number >= 0) return null;
    for (final item in phone) {
      if (item.number == number) return item;
    }
    return null;
  }

  /// The server's proposals that a change of the phone takes the place of.
  Set<int> _hidden() => {
    for (final item in phone)
      if (item.isProposal && !_dropped.contains(item.number)) ...item.revises,
  };

  List<Proposal> _ofPhone() => [
    for (final item in phone)
      if (item.isProposal && !_dropped.contains(item.number))
        if (item.spanIn(_body.text) case final span?)
          Proposal(
            id: item.number,
            rev: 0,
            from: span.$1,
            to: span.$2,
            replacement: item.answer,
            by: item.by,
          ),
  ];

  /// The owner decided on [id]: what it revised goes with it.
  void _drop(int id) {
    _dropped
      ..add(id)
      ..addAll(_item(id)?.revises ?? const []);
  }

  /// The questions that the phone answered, placed in the text.
  List<Ask> get phoneAsks => [
    for (final item in phone)
      if (!item.isProposal)
        Ask(
          span: item.text.substring(item.from, item.to),
          question: item.words,
          answer: item.answer,
          by: item.by,
        ),
  ];

  /// Takes [item] in; false when the text no longer has a place for it.
  bool take(PhoneItem item) {
    if (!item.isProposal) {
      phone.add(item);
      return true;
    }
    final span = item.spanIn(_body.text);
    if (span == null) return false;
    final revised = {...item.revises};
    final there = {for (final proposal in _shown) proposal.id};
    if (!there.containsAll(revised)) return false;
    final overlaps = _shown.any(
      (other) =>
          !revised.contains(other.id) &&
          other.from < span.$2 &&
          span.$1 < other.to,
    );
    if (overlaps) return false;
    // An older change of the phone goes, and hands on what it revised.
    final inherited = <int>{};
    for (final id in revised.where((id) => id < 0)) {
      final old = _item(id)!;
      phone.remove(old);
      inherited.addAll(old.revises);
    }
    phone.add(
      PhoneItem.proposal(
        job: item.job,
        by: item.by,
        text: item.text,
        from: item.from,
        to: item.to,
        words: item.words,
        answer: item.answer,
        number: item.number,
        previous: item.previous,
        revises: [...revised.where((id) => id > 0), ...inherited],
      ),
    );
    _recount();
    return true;
  }

  /// Whether the owner took or dropped [item].
  bool isDecided(PhoneItem item) => _dropped.contains(item.number);

  /// The server's proposals that [item] still takes the place of.
  List<int> stillThere(PhoneItem item) => [
    for (final proposal in _server?.proposals ?? const <Proposal>[])
      if (item.revises.contains(proposal.id)) proposal.id,
  ];

  /// Lets go of [item], that the server has or that has no place any more.
  /// The server gave it [number] in [now].
  void handed(PhoneItem item, {int? number, DraftState? now}) {
    // Decided or replaced while it was on its way: so is the server's.
    final replaced = !phone.remove(item);
    if ((_dropped.remove(item.number) || replaced) && number != null) {
      _dropped.add(number);
    }
    if (number != null && now != null) {
      numbers[item.number] = number;
      final rev = [
        for (final proposal in now.proposals)
          if (proposal.id == number) proposal.rev,
      ].firstOrNull;
      for (final steps in [_undo, _redo]) {
        for (final (index, step) in steps.indexed) {
          steps[index] = _Step(
            step.body,
            [
              for (final old in step.shown)
                if (old.id == item.number)
                  Proposal(
                    id: number,
                    rev: rev ?? 0,
                    from: old.from,
                    to: old.to,
                    replacement: old.replacement,
                    by: old.by,
                  )
                else
                  old,
            ],
            step.newest,
            step.lowest,
          );
        }
      }
    }
    _recount();
  }

  void _readPhone(Object? json) {
    if (json case {'phone': final List<Object?> items}) {
      phone.addAll(items.map(PhoneItem.read).nonNulls);
    }
    if (json case {'begun': final List<Object?> marks}) {
      begun.addAll(marks.map(Begun.read).nonNulls);
    }
    if (json case {'pending': final List<Object?> asked}) {
      pending.addAll(asked.map(Pending.read).nonNulls);
    }
    if (json case {'start': final Object? kept}) start = PhoneStart.read(kept);
  }

  void _forgetPhone() {
    phone.clear();
    begun.clear();
    pending.clear();
    start = null;
  }

  /// Takes over what [other], the copy of a tab that is gone, got from the
  /// phone. Its local ids may be taken here: they get new ones.
  void _mergePhone(WorkingCopy other) {
    final known = {for (final item in phone) item.job};
    for (final item in other.phone) {
      if (known.contains(item.job)) continue;
      if (!item.isProposal) {
        phone.add(item);
        continue;
      }
      final number = nextNumber;
      _lowest = number;
      if (other._dropped.contains(item.number)) _dropped.add(number);
      phone.add(
        PhoneItem.proposal(
          job: item.job,
          by: item.by,
          text: item.text,
          from: item.from,
          to: item.to,
          words: item.words,
          answer: item.answer,
          number: number,
          previous: item.previous,
          revises: item.revises,
        ),
      );
    }
    start ??= other.start;
    final asked = {for (final one in pending) one.job};
    pending.addAll(other.pending.where((one) => !asked.contains(one.job)));
    begun.addAll(other.begun.where((mark) => !begun.any(mark.isSame)));
  }
}
