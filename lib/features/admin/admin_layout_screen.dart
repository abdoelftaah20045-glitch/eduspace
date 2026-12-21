import 'package:flutter/material.dart';

import '../../core/l10n.dart';
import '../../core/remote_ui.dart';
import 'data/admin_tools_repo.dart';

/// One controllable element: id used by the app, label key for its name.
class _Item {
  const _Item(this.id, this.label, [this.name]);
  final String id;
  final String label;
  final String? name;
}

const _courseItems = [
  _Item('courses.search', 'search_courses'),
  _Item('courses.categories', 'cat_all'),
  _Item('courses.filters', 'cat_in_progress'),
  _Item('courses.continue', 'continue_learning'),
];
const _certItems = [
  _Item('cert.logo', 'cert_logo'),
  _Item('cert.signature', 'cert_signature'),
  _Item('cert.qr', 'cert_qr'),
];
const _coursePage = [
  _Item('course.progress', 'cd_complete'),
  _Item('course.stats', 'level_label'),
  _Item('course.learn', 'cd_learn'),
  _Item('course.skills', 'cd_skills'),
  _Item('course.about', 'cd_about'),
  _Item('course.syllabus', 'cd_syllabus'),
  _Item('course.schedule', 'cd_weekly'),
  _Item('course.instructor', 'cd_instructor'),
  _Item('course.details', 'cd_details'),
  _Item('course.reviews', 'cd_reviews'),
];

const _home = [
  _Item('home.continue', 'continue_learning', 'lay_home_continue'),
  _Item('home.banner', 'ann_title', 'lay_home_banner'),
  _Item('home.my_courses', 'my_courses', 'lay_home_my'),
  _Item('home.lives', 'lv_title', 'lay_home_lives'),
  _Item('home.plan', 'planner_title', 'lay_home_plan'),
  _Item('home.best', 'tab_courses', 'lay_home_best'),
  _Item('home.new_list', 'tab_courses', 'lay_home_new'),
  _Item('home.free', 'tab_courses', 'lay_home_free'),
  _Item('home.books', 'library_label', 'lay_home_books'),
  _Item('home.videos', 'tab_courses', 'lay_home_videos'),
  _Item('home.new_courses', 'tab_courses', 'lay_home_newc'),
  _Item('home.exams', 'tab_exams', 'lay_home_exams'),
  _Item('home.quote', 'discover_label', 'lay_home_quote'),
  _Item('home.discover', 'discover_label', 'lay_home_discover'),
  _Item('home.tiles', 'sections_label', 'lay_home_tiles'),
  // Four sections the home already asks RemoteUi about, with no switch to ask
  // them from: an admin could not hide the activity feed, the announcements,
  // the assignments or the numbers card.
  _Item('home.activity', 'ins_recent'),
  _Item('home.announcements', 'ann_title'),
  _Item('home.assignments', 'assignments_label'),
  _Item('home.stats', 'lay_home_stats'),
];
const _quick = [
  _Item('quick.courses', 'my_courses'),
  _Item('quick.lives', 'lv_title'),
  _Item('quick.exams', 'tab_exams'),
  _Item('quick.library', 'library_label'),
  _Item('quick.qbank', 'qb_title'),
  _Item('quick.schedule', 'sch_title'),
  _Item('quick.certs', 'my_certificates'),
  _Item('quick.support', 'support'),
];
const _drawer = [
  _Item('drawer.qb_title', 'qb_title'),
  _Item('drawer.sch_title', 'sch_title'),
  _Item('drawer.planner_title', 'planner_title'),
  _Item('drawer.perf_title', 'perf_title'),
  _Item('drawer.ai_title', 'ai_title'),
  _Item('drawer.help_title', 'help_title'),
  _Item('drawer.lb_title', 'lb_title'),
  _Item('drawer.lv_title', 'lv_title'),
  _Item('drawer.ann_title', 'ann_title'),
  _Item('drawer.notifications', 'notifications'),
  _Item('drawer.dr_library', 'dr_library'),
  _Item('drawer.dr_favorites', 'dr_favorites'),
];

const _tabItems = [
  _Item('tab.my', 'my_courses'),
  _Item('tab.courses', 'tab_courses'),
  _Item('tab.exams', 'tab_exams'),
  _Item('tab.library', 'library_label'),
];
const _profileItems = [
  _Item('profile.edit', 'edit_profile'),
  _Item('profile.favorites', 'favorites'),
  _Item('profile.certs', 'my_certificates'),
  _Item('profile.library', 'library_label'),
  _Item('profile.downloads', 'dl_title'),
  _Item('profile.support', 'support'),
  _Item('profile.settings', 'settings'),
];

/// Admin: show/hide and reorder Home sections, Home tiles and menu items.
class AdminLayoutScreen extends StatefulWidget {
  const AdminLayoutScreen({super.key});

  @override
  State<AdminLayoutScreen> createState() => _AdminLayoutScreenState();
}

class _AdminLayoutScreenState extends State<AdminLayoutScreen> {
  bool _loading = true;
  bool _saving = false;
  final Map<String, bool> _vis = {};
  late List<_Item> _quickOrder;
  late List<_Item> _drawerOrder;
  late List<_Item> _cpOrder;
  late List<_Item> _homeOrder;
  late List<_Item> _tabOrder;

  @override
  void initState() {
    super.initState();
    _quickOrder = [..._quick];
    _drawerOrder = [..._drawer];
    _cpOrder = [..._coursePage];
    _homeOrder = [..._home];
    _tabOrder = [..._tabItems];
    RemoteUi.load().then((_) {
      for (final it in [..._home, ..._quick, ..._drawer, ..._courseItems, ..._certItems, ..._coursePage, ..._tabItems, ..._profileItems]) {
        _vis[it.id] = RemoteUi.visible(it.id);
      }
      int ord(_Item a, List<_Item> base) =>
          RemoteUi.order(a.id, base.indexOf(a));
      _quickOrder.sort((a, b) => ord(a, _quick).compareTo(ord(b, _quick)));
      _drawerOrder.sort((a, b) => ord(a, _drawer).compareTo(ord(b, _drawer)));
      _homeOrder.sort((a, b) => ord(a, _home).compareTo(ord(b, _home)));
      _tabOrder.sort((a, b) => ord(a, _tabItems).compareTo(ord(b, _tabItems)));
      _cpOrder.sort((a, b) => ord(a, _coursePage).compareTo(ord(b, _coursePage)));
      if (mounted) setState(() => _loading = false);
    });
  }

  Future<void> _save() async {
    final s = S.of(context);
    setState(() => _saving = true);
    final out = <String, Map<String, dynamic>>{};
    for (var i = 0; i < _homeOrder.length; i++) {
      final it = _homeOrder[i];
      out[it.id] = {'visible': _vis[it.id] ?? true, 'order': i};
    }
    for (var i = 0; i < _quickOrder.length; i++) {
      final it = _quickOrder[i];
      out[it.id] = {'visible': _vis[it.id] ?? true, 'order': i};
    }
    for (final it in [..._courseItems, ..._certItems, ..._profileItems]) {
      out[it.id] = {'visible': _vis[it.id] ?? true};
    }
    for (var i = 0; i < _tabOrder.length; i++) {
      final it = _tabOrder[i];
      out[it.id] = {'visible': _vis[it.id] ?? true, 'order': i};
    }
    for (var i = 0; i < _cpOrder.length; i++) {
      final it = _cpOrder[i];
      out[it.id] = {'visible': _vis[it.id] ?? true, 'order': i};
    }
    for (var i = 0; i < _drawerOrder.length; i++) {
      final it = _drawerOrder[i];
      out[it.id] = {'visible': _vis[it.id] ?? true, 'order': i};
    }
    try {
      // Applied only after the server took it: a refused save used to change
      // the layout on this phone and revert on the next start, with no word.
      await AdminToolsRepository.saveSetting('ui_layout', out);
      RemoteUi.setLayout(out);
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(s.t('saved'))));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(s.t('generic_error'))));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _title(String t) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 16, 4, 6),
        child: Text(t,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
      );

  Widget _switch(S s, _Item it) => SwitchListTile(
        dense: true,
        value: _vis[it.id] ?? true,
        // The name key when there is one: five home sections share the
        // 'tab_courses' label, and the switch row used to show five identical
        // "Courses" titles with no way to tell which section it hides. The
        // reorder list below already shows the specific name.
        title: Text(s.t(it.name ?? it.label)),
        onChanged: (v) => setState(() => _vis[it.id] = v),
      );

  Future<void> _rename(S s, _Item it) async {
    final lang = Localizations.localeOf(context).languageCode;
    final c = TextEditingController(text: s.t(it.label));
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.t(it.name ?? it.label)),
        content: TextField(controller: c, decoration: InputDecoration(labelText: s.t('lay_visible_text'))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(s.t('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(s.t('save'))),
        ],
      ),
    );
    final v = c.text.trim();
    if (ok != true || v.isEmpty) return;
    try {
      final next = {
        for (final e in RemoteUi.texts.entries) e.key: Map<String, String>.from(e.value),
      };
      next[it.label] = {...(next[it.label] ?? <String, String>{}), lang: v};
      await AdminToolsRepository.saveSetting('ui_texts', next);
      RemoteUi.setTexts(next);
      if (mounted) setState(() {});
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s.t('generic_error'))));
      }
    }
  }

  Widget _reorder(S s, List<_Item> list) => ReorderableListView(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        buildDefaultDragHandles: false,
        // onReorderItem already adjusts newIndex for the removed item, so the
        // old "if (b > a) b -= 1" would move it one place too far.
        onReorderItem: (a, b) => setState(() {
          list.insert(b, list.removeAt(a));
        }),
        children: [
          for (var i = 0; i < list.length; i++)
            SwitchListTile(
              key: ValueKey(list[i].id),
              dense: true,
              secondary: Row(mainAxisSize: MainAxisSize.min, children: [
                ReorderableDragStartListener(index: i, child: const Icon(Icons.drag_handle)),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.arrow_upward),
                  onPressed: i == 0 ? null : () => setState(() => list.insert(i - 1, list.removeAt(i))),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.arrow_downward),
                  onPressed: i == list.length - 1 ? null : () => setState(() => list.insert(i + 1, list.removeAt(i))),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.edit),
                  onPressed: () => _rename(s, list[i]),
                ),
              ]),
              value: _vis[list[i].id] ?? true,
              title: Text(s.t(list[i].name ?? list[i].label)),
              onChanged: (v) => setState(() => _vis[list[i].id] = v),
            ),
        ],
      );

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(s.t('ui_layout'))),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.only(bottom: 90),
              children: [
                _title(s.t('lay_tab_bar')),
                _reorder(s, _tabOrder),
                _title(s.t('tab_account')),
                for (final it in _profileItems) _switch(s, it),
                _title(s.t('ui_layout_home')),
                _reorder(s, _homeOrder),
                _title(s.t('tab_courses')),
                for (final it in _courseItems) _switch(s, it),
                _title(s.t('cd_about')),
                _reorder(s, _cpOrder),
                _title(s.t('ui_layout_tiles')),
                _reorder(s, _quickOrder),
                _title(s.t('my_certificates')),
                for (final it in _certItems) _switch(s, it),
                _title(s.t('ui_layout_menu')),
                _reorder(s, _drawerOrder),
              ],
            ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _saving ? null : _save,
        icon: const Icon(Icons.save),
        label: Text(s.t('save')),
      ),
    );
  }
}
