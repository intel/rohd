// Copyright (C) 2021-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// synchronous_propogator.dart
// Ultra light-weight events for signal propagation
//
// 2021 August 3
// Author: Max Korbel <max.korbel@intel.com>

import 'package:meta/meta.dart';

/// A controller for a [SynchronousEmitter] that allows for
/// adding of events of type [T] to be emitted.
class SynchronousPropagator<T> {
  /// The [SynchronousEmitter] which sends events added to this.
  final SynchronousEmitter<T> emitter = SynchronousEmitter<T>();

  /// When set to `true`, will throw an exception if an event
  /// added is reentrant.
  bool throwOnReentrance = false;

  /// Adds a new event [t] to be emitted from [emitter].
  void add(T t) {
    if (throwOnReentrance && emitter.isEmitting) {
      throw Exception('Disallowed reentrance occurred.');
    }
    emitter.emit(t);
  }
}

/// A stream of events of type [T] that can be synchronously listened to.
class SynchronousEmitter<T> {
  /// Registers a new listener [f] to be notified with an event of
  /// type [T] as an argument whenever that event is to be emitted.
  ///
  /// Returns a [SynchronousSubscription] representing this listener which can
  /// be cancelled.
  SynchronousSubscription<T> listen(void Function(T args) f) {
    final subscription = SynchronousSubscription<T>(f);
    _add(subscription);
    return subscription;
  }

  /// The functions of [_subscriptions], in the same positions.
  ///
  /// These are kept here, in a list with no storage of its own to reach, so
  /// that emitting follows as few references as possible.
  // ignore: unsafe_variance - only called with T, private
  List<void Function(T args)?> _functions = List.filled(0, null);

  /// The listeners, in the order to notify them, in positions below [_length].
  ///
  /// A subscription cancelled while emitting leaves `null` here, and in
  /// [_functions], until emitting completes.
  List<SynchronousSubscription<T>?> _subscriptions = List.filled(0, null);

  /// The number of positions used in [_subscriptions].
  int _length = 0;

  /// The number of calls to [emit] which have not yet returned.
  int _emitting = 0;

  /// Whether a subscription has been cancelled while emitting.
  bool _hasGaps = false;

  /// Whether anything is listening.
  bool get hasListeners => _length != 0;

  /// Returns `true` iff this is currently emitting.
  ///
  /// Useful for reentrance checking.
  bool get isEmitting => _emitting != 0;

  /// Sends out [t] to all listeners, including any added while doing so.
  @internal
  void emit(T t) {
    _emitting++;

    // the lists may be replaced or extended by a listener, so do not hold them
    for (var i = 0; i < _length; i++) {
      final function = _functions[i];
      if (function != null) {
        function(t);
      }
    }

    if (--_emitting == 0 && _hasGaps) {
      _closeGaps();
    }
  }

  void _add(SynchronousSubscription<T> subscription) {
    if (_length == _functions.length) {
      final capacity = _length == 0 ? 1 : 2 * _length;
      _functions = List.filled(capacity, null)
        ..setRange(0, _length, _functions);
      _subscriptions = List.filled(capacity, null)
        ..setRange(0, _length, _subscriptions);
    }

    _functions[_length] = subscription._func;
    _subscriptions[_length] = subscription;
    _length++;
    subscription._emitter = this;
  }

  void _remove(SynchronousSubscription<T> subscription) {
    final index = _subscriptions.indexOf(subscription);
    if (index < 0) {
      return;
    }

    _functions[index] = null;
    _subscriptions[index] = null;
    subscription._emitter = null;

    if (_emitting != 0) {
      // positions must not move under an emit in progress
      _hasGaps = true;
    } else {
      _closeGaps();
    }
  }

  /// Moves the listeners together into the first positions.
  void _closeGaps() {
    var kept = 0;
    for (var i = 0; i < _length; i++) {
      final subscription = _subscriptions[i];
      if (subscription != null) {
        _functions[kept] = _functions[i];
        _subscriptions[kept] = subscription;
        kept++;
      }
    }
    for (var i = kept; i < _length; i++) {
      _functions[i] = null;
      _subscriptions[i] = null;
    }
    _length = kept;
    _hasGaps = false;
  }

  /// Tells this emitter to adopt all behavior of [other].
  ///
  /// Tells this emitter to perform all the actions of [other] each
  /// time this would propagate.  Also clears all actions from [other]
  /// so that it will not execute anything in the future.
  void adopt(SynchronousEmitter<T> other) {
    for (var i = 0; i < other._length; i++) {
      final subscription = other._subscriptions[i];
      if (subscription != null) {
        other._functions[i] = null;
        other._subscriptions[i] = null;
        _add(subscription);
      }
    }

    if (other._emitting != 0) {
      other._hasGaps = true;
    } else {
      other._length = 0;
    }
  }
}

/// Represents a subscription generated by listening to a [SynchronousEmitter].
class SynchronousSubscription<T> {
  /// The [Function] to execute when this subscription is triggered by an event.
  // ignore: unsafe_variance - only called with T, private
  final void Function(T args) _func;

  /// If true, then this subscription is actively triggering [_func] on the
  /// registered event.
  bool get isActive => !_cancelled;

  /// Keeps track of whether this subscription has been cancelled.
  bool _cancelled = false;

  /// What this is listening to, if anything.
  SynchronousEmitter<T>? _emitter;

  /// Constructs a new subscription so that [_func] executes on certain events.
  SynchronousSubscription(this._func);

  /// Cancels the subscription, so that [_func] will no longer be called when
  /// the listened-to event occurs.
  ///
  /// Calling this will make [isActive] `false`.
  void cancel() {
    if (!_cancelled) {
      _emitter?._remove(this);
    }
    _cancelled = true;
  }
}
