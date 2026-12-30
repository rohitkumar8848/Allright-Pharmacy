import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../api.dart';
import '../models.dart';
import '../widgets.dart';

class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key, this.category});
  final String? category;
  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  static const _page = 20;
  final _text = TextEditingController();
  Timer? _wait;
  List<Product> _found = [];
  bool _loading = false, _more = false, _searched = false;
  String? _error;
  int _start = 0, _request = 0;

  @override
  void initState() {
    super.initState();
    if (widget.category != null) _search();
  }

  @override
  void dispose() {
    _wait?.cancel();
    _text.dispose();
    super.dispose();
  }

  void _typed(String _) {
    _wait?.cancel();
    _wait = Timer(const Duration(milliseconds: 300), _search);
  }

  Future<void> _search({bool next = false}) async {
    final q = _text.text.trim();
    final id = ++_request;
    if (q.length < 2 && widget.category == null) {
      setState(() {
        _found = [];
        _searched = _more = _loading = false;
      });
      return;
    }
    final start = next ? _start + _page : 0;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = products(
        await context.read<Api>().get('store.search', {'q': q, 'start': '$start', 'category': ?widget.category}),
      );
      if (!mounted || id != _request) return;
      setState(() {
        _found = next ? [..._found, ...r] : r;
        _start = start;
        _more = r.length == _page;
        _searched = true;
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted || id != _request) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: TextField(
          controller: _text,
          autofocus: widget.category == null,
          textInputAction: TextInputAction.search,
          onChanged: _typed,
          decoration: InputDecoration(
            hintText: widget.category == null ? 'Medicine or salt name' : 'Search in ${widget.category}',
            border: InputBorder.none,
          ),
        ),
        actions: const [CartButton()],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(2),
          child: _loading ? const LinearProgressIndicator(minHeight: 2) : const Divider(height: 2),
        ),
      ),
      body: _error != null
          ? Notice(icon: Icons.cloud_off, title: _error!, action: 'Try again', onAction: _search)
          : _found.isEmpty
          ? Notice(
              icon: Icons.search,
              title: _searched ? 'Nothing matches that' : 'Search by brand or salt',
              body: _searched
                  ? 'Check the spelling, or search the salt name printed on the strip.'
                  : 'For example, telmisartan or the brand on your prescription.',
            )
          : ListView.separated(
              itemCount: _found.length + (_more ? 1 : 0),
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (_, i) => i < _found.length
                  ? ProductTile(_found[i])
                  : TextButton(onPressed: _loading ? null : () => _search(next: true), child: const Text('Show more')),
            ),
    );
  }
}
