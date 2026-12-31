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

  /// Registers [subscription], which is notified through
  /// [SynchronousSubscription.notify], and returns it.
  @internal
  SynchronousSubscription<T> subscribe(
      SynchronousSubscription<T> subscription) {
    _add(subscription);
    return subscription;
  }

  /// The listeners, in the order to notify them, in positions below [_length].
  ///
  /// A subscription cancelled while emitting leaves `null` here until emitting
  /// completes.
  List<SynchronousSubscription<T>?> _subscriptions = List.filled(0, null);

  /// The number of positions used in [_subscriptions].
  int _length = 0;

  /// The number of calls to [emit] which have not yet returned.
  int _emitting = 0;

  /// Whether a subscription has been cancelled while emitting.
  bool _hasGaps = false;

  /// The listener when there is exactly one, which is the usual case, so that
  /// notifying it does not reach [_subscriptions].
  SynchronousSubscription<T>? _only;

  /// Keeps [_only] in step with a change to the listeners.
  void _listenersChanged() {
    // a cancelled listener leaves null in its position
    _only = _length == 1 ? _subscriptions[0] : null;
    listenersChanged();
  }

  /// Called whenever a listener is added or removed.
  @protected
  @internal
  void listenersChanged() {}

  /// The listeners, in the order they are notified.
  @internal
  List<SynchronousSubscription<T>> get listeners => [
        for (var i = 0; i < _length; i++)
          if (_subscriptions[i] case final subscription?) subscription
      ];

  /// Removes the first [count] listeners, without cancelling them, and returns
  /// them in the order they would have been notified, for something which
  /// notifies them itself from now on, or does what they do.
  ///
  /// One for which [isForgotten] is true is no longer listening to this at
  /// all. Another still counts this as what it listens to: cancelling it is
  /// seen through [SynchronousSubscription.isActive], and replacing it through
  /// [replaceTaken].
  ///
  /// Nothing is removed while this is emitting.
  @internal
  List<SynchronousSubscription<T>> takeFirst(int count,
      {required bool Function(SynchronousSubscription<T> subscription)
          isForgotten}) {
    final taken = <SynchronousSubscription<T>>[];
    if (isEmitting) {
      return taken;
    }

    for (var i = 0; i < _length && taken.length < count; i++) {
      final subscription = _subscriptions[i];
      if (subscription != null) {
        taken.add(subscription);
        _subscriptions[i] = null;
        if (isForgotten(subscription)) {
          subscription._emitter = null;
        }
      }
    }
    if (taken.isNotEmpty) {
      _closeGaps();
    }
    return taken;
  }

  /// Has whatever notifies [subscription], which was taken by [takeFirst],
  /// notify [replacement] in its place, and returns whether it does.
  @protected
  @internal
  bool replaceTaken(SynchronousSubscription<T> subscription,
          SynchronousSubscription<T> replacement) =>
      false;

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

    var i = 0;
    final only = _only;
    if (only != null) {
      only.notify(t);
      i = 1;
    }

    // the list may be replaced or extended by a listener, so do not hold it
    for (; i < _length; i++) {
      final subscription = _subscriptions[i];
      if (subscription != null) {
        subscription.notify(t);
      }
    }

    if (--_emitting == 0 && _hasGaps) {
      _closeGaps();
    }
  }

  void _add(SynchronousSubscription<T> subscription) {
    if (_length == _subscriptions.length) {
      final capacity = _length == 0 ? 1 : 2 * _length;
      _subscriptions = List.filled(capacity, null)
        ..setRange(0, _length, _subscriptions);
    }

    _subscriptions[_length] = subscription;
    _length++;
    subscription._emitter = this;
    _listenersChanged();
  }

  /// Puts [replacement] in the position of [subscription].
  void _replace(SynchronousSubscription<T> subscription,
      SynchronousSubscription<T> replacement) {
    final index = _subscriptions.indexOf(subscription);
    if (index < 0) {
      // it may have been taken, to be notified by something else
      if (replaceTaken(subscription, replacement)) {
        replacement._emitter = this;
        subscription._emitter = null;
      }
      return;
    }
    _subscriptions[index] = replacement;
    replacement._emitter = this;
    subscription._emitter = null;
    _listenersChanged();
  }

  void _remove(SynchronousSubscription<T> subscription) {
    final index = _subscriptions.indexOf(subscription);
    if (index < 0) {
      return;
    }

    _subscriptions[index] = null;
    subscription._emitter = null;

    if (_emitting != 0) {
      // positions must not move under an emit in progress
      _hasGaps = true;
      _listenersChanged();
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
        _subscriptions[kept] = subscription;
        kept++;
      }
    }
    for (var i = kept; i < _length; i++) {
      _subscriptions[i] = null;
    }
    _length = kept;
    _hasGaps = false;
    _listenersChanged();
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
        other._subscriptions[i] = null;
        _add(subscription);
      }
    }

    if (other._emitting != 0) {
      other._hasGaps = true;
    } else {
      other._length = 0;
    }
    other._listenersChanged();
  }
}

/// Represents a subscription generated by listening to a [SynchronousEmitter].
///
/// A subclass made with [SynchronousSubscription.direct] is notified by
/// overriding [notify], so that notifying it reaches no function.
class SynchronousSubscription<T> {
  /// The [Function] to execute when this subscription is triggered by an event,
  /// unless [notify] is overridden.
  // ignore: unsafe_variance - only called with T, private
  void Function(T args)? _func;

  /// Has [f] executed from now on in place of the function this was listening
  /// with, in the same position among the listeners.
  @internal
  // ignore: use_setters_to_change_properties - an action, like replaceWith
  void rebind(void Function(T args) f) {
    _func = f;
  }

  /// Has [replacement] notified from now on in place of this, in the same
  /// position among the listeners, after which this is cancelled.
  @internal
  void replaceWith(SynchronousSubscription<T> replacement) {
    if (!_cancelled) {
      _emitter?._replace(this, replacement);
    }
    _cancelled = true;
  }

  /// Notifies this of the event [args].
  @internal
  void notify(T args) => _func!(args);

  /// If true, then this subscription is actively triggering [_func] on the
  /// registered event.
  bool get isActive => !_cancelled;

  /// Keeps track of whether this subscription has been cancelled.
  bool _cancelled = false;

  /// What this is listening to, if anything.
  SynchronousEmitter<T>? _emitter;

  /// What this is listening to, if anything.
  @internal
  SynchronousEmitter<T>? get emitter => _emitter;

  /// Constructs a new subscription so that [_func] executes on certain events.
  SynchronousSubscription(void Function(T args) this._func);

  /// Constructs a subscription for a subclass which overrides [notify].
  @internal
  SynchronousSubscription.direct();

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
