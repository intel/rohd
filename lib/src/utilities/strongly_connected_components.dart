// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// strongly_connected_components.dart
// Finds loops in a directed graph.
//
// 2026 December 29
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:collection';
import 'dart:math';

/// Finds the loops in the graph reachable from [roots], where [successors]
/// provides the nodes each node leads to.
///
/// Returns each group of two or more nodes which can all reach each other.
/// Nodes are compared by identity. Uses Tarjan's algorithm, so the time taken
/// is linear in the number of nodes and edges reached.
List<List<T>> stronglyConnectedComponents<T extends Object>(
    Iterable<T> roots, Iterable<T> Function(T node) successors) {
  final ids = HashMap<T, int>.identity();
  final lowest = <int>[];
  final isOnStack = <bool>[];
  final stack = <T>[];
  final components = <List<T>>[];

  // an explicit stack of (node, id, remaining successors), since recursion
  // would overflow on long chains of logic
  final pending = <(T, int, Iterator<T>)>[];

  void visit(T node) {
    final id = lowest.length;
    ids[node] = id;
    lowest.add(id);
    isOnStack.add(true);
    stack.add(node);
    pending.add((node, id, successors(node).iterator));
  }

  for (final root in roots) {
    if (ids.containsKey(root)) {
      continue;
    }

    visit(root);
    while (pending.isNotEmpty) {
      final (node, id, remaining) = pending.last;

      if (remaining.moveNext()) {
        final next = remaining.current;
        final nextId = ids[next];
        if (nextId == null) {
          visit(next);
        } else if (isOnStack[nextId]) {
          lowest[id] = min(lowest[id], nextId);
        }
        continue;
      }

      pending.removeLast();
      if (pending.isNotEmpty) {
        final parentId = pending.last.$2;
        lowest[parentId] = min(lowest[parentId], lowest[id]);
      }

      if (lowest[id] == id) {
        final component = <T>[];
        T member;
        do {
          member = stack.removeLast();
          isOnStack[ids[member]!] = false;
          component.add(member);
        } while (!identical(member, node));

        if (component.length > 1) {
          components.add(component);
        }
      }
    }
  }

  return components;
}
