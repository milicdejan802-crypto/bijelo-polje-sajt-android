import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const red = Color(0xFFC71925);
const dark = Color(0xFF202124);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  const url = String.fromEnvironment('SUPABASE_URL');
  const key = String.fromEnvironment('SUPABASE_ANON_KEY');
  if (url.isNotEmpty && key.isNotEmpty) {
    await Supabase.initialize(url: url, anonKey: key);
  }
  runApp(const BijeloPoljeApp());
}

bool get backendReady {
  const url = String.fromEnvironment('SUPABASE_URL');
  const key = String.fromEnvironment('SUPABASE_ANON_KEY');
  return url.isNotEmpty && key.isNotEmpty;
}

SupabaseClient get db => Supabase.instance.client;

class BijeloPoljeApp extends StatelessWidget {
  const BijeloPoljeApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Bijelo Polje sajt',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(seedColor: red, primary: red),
          scaffoldBackgroundColor: const Color(0xFFF6F6F6),
          appBarTheme:
              const AppBarTheme(backgroundColor: red, foregroundColor: Colors.white),
          useMaterial3: true,
        ),
        home: const HomePage(),
      );
}

class NewsItem {
  final String id, title, summary, body, category, imageUrl;
  final DateTime? publishedAt;
  NewsItem.fromMap(Map<String, dynamic> m)
      : id = '${m['id'] ?? ''}',
        title = '${m['title'] ?? ''}',
        summary = '${m['summary'] ?? ''}',
        body = '${m['content'] ?? ''}',
        category = '${m['category_name'] ?? m['category'] ?? 'Vijesti'}',
        imageUrl = '${m['image_url'] ?? ''}',
        publishedAt = DateTime.tryParse('${m['published_at'] ?? ''}');
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int tab = 0, slide = 0;
  bool loading = false;
  List<NewsItem> news = [];
  List<String> categories = [];
  String? loadError, categoryError;

  @override
  void initState() {
    super.initState();
    loadNews();
    loadCategories();
  }

  Future<void> loadNews() async {
    if (!backendReady) {
      if (mounted) setState(() => loading = false);
      return;
    }
    if (mounted) setState(() => loading = true);
    try {
      final data = await db.from('news').select('*').eq('is_published', true)
          .order('published_at', ascending: false).limit(40);
      news = (data as List)
          .map((e) => NewsItem.fromMap(Map<String, dynamic>.from(e)))
          .toList();
      loadError = null;
      if (news.isNotEmpty) slide = slide % (news.length < 4 ? news.length : 4);
    } catch (e) {
      loadError = e.toString();
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> loadCategories() async {
    if (!backendReady) return;
    try {
      final data = await db.from('categories').select('name').order('name');
      if (!mounted) return;
      setState(() {
        categories = (data as List)
            .map((e) => '${e['name']}')
            .where((v) => v.isNotEmpty)
            .toList();
        categoryError = null;
      });
    } catch (e) {
      if (mounted) setState(() => categoryError = e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      _home(),
      _categoryPage(),
      const MediaPage(video: false),
      const MediaPage(video: true),
      const AuthPage(),
    ];
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 16,
        title: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('BIJELO POLJE SAJT',
                style: TextStyle(fontWeight: FontWeight.w900, letterSpacing: .4)),
            Text('VIJESTI • INFORMACIJE • DOGAĐAJI',
                style: TextStyle(fontSize: 9, letterSpacing: 1.1)),
          ],
        ),
        actions: [
          IconButton(onPressed: loadNews, icon: const Icon(Icons.refresh)),
          IconButton(
              onPressed: () => showSearch(
                  context: context, delegate: NewsSearch(news)),
              icon: const Icon(Icons.search)),
        ],
      ),
      body: IndexedStack(index: tab, children: pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: tab,
        onDestinationSelected: (v) => setState(() => tab = v),
        destinations: const [
          NavigationDestination(
              icon: Icon(Icons.home_outlined),
              selectedIcon: Icon(Icons.home),
              label: 'Početna'),
          NavigationDestination(
              icon: Icon(Icons.grid_view), label: 'Kategorije'),
          NavigationDestination(
              icon: Icon(Icons.photo_library_outlined), label: 'Galerija'),
          NavigationDestination(
              icon: Icon(Icons.play_circle_outline), label: 'Video'),
          NavigationDestination(
              icon: Icon(Icons.person_outline), label: 'Prijava / registracija'),
        ],
      ),
    );
  }

  Widget _home() {
    final latest = news.take(4).toList();
    return RefreshIndicator(
      onRefresh: loadNews,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        children: [
          const Text('NAJNOVIJE VIJESTI',
              style: TextStyle(
                  fontWeight: FontWeight.w900, fontSize: 19, color: dark)),
          const SizedBox(height: 12),
          if (!backendReady)
            const SetupNotice()
          else if (loading)
            const SizedBox(
                height: 170, child: Center(child: CircularProgressIndicator()))
          else if (loadError != null)
            ErrorNotice(
                title: 'Greška pri učitavanju vijesti',
                details: loadError!,
                onRetry: loadNews)
          else if (latest.isEmpty)
            const EmptyNotice(text: 'Još nema objavljenih vijesti.')
          else
            _slider(latest),
          const SizedBox(height: 22),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text('Posljednje objave',
                  style: TextStyle(fontWeight: FontWeight.w900, fontSize: 19)),
              TextButton(onPressed: loadNews, child: const Text('Osvježi')),
            ],
          ),
          if (news.isEmpty && backendReady && !loading)
            const EmptyNotice(
                text: 'Vijesti će se pojaviti ovdje nakon objavljivanja.')
          else
            ...news.map((n) => NewsCard(
                item: n,
                onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                        builder: (_) => NewsDetailPage(item: n))))),
        ],
      ),
    );
  }

  Widget _slider(List<NewsItem> items) => Column(
        children: [
          Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (_) => NewsDetailPage(
                          item: items[slide % items.length]))),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: AspectRatio(
                  aspectRatio: 16 / 9,
                  child: Stack(fit: StackFit.expand, children: [
                    _image(items[slide % items.length].imageUrl),
                    DecoratedBox(
                      decoration: BoxDecoration(
                          gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                            Colors.transparent,
                            Colors.black.withOpacity(.88)
                          ])),
                    ),
                    Positioned(
                      left: 16,
                      right: 16,
                      bottom: 18,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 9, vertical: 5),
                            decoration: BoxDecoration(
                                color: red,
                                borderRadius: BorderRadius.circular(4)),
                            child: const Text('ISTAKNUTO',
                                style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold)),
                          ),
                          const SizedBox(height: 8),
                          Text(items[slide % items.length].title,
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w900,
                                  fontSize: 19)),
                        ],
                      ),
                    ),
                    Positioned(
                      top: 8,
                      right: 8,
                      child: Row(
                        children: List.generate(
                            items.length,
                            (i) => GestureDetector(
                                  onTap: () => setState(() => slide = i),
                                  child: Container(
                                      width: 8,
                                      height: 8,
                                      margin: const EdgeInsets.all(3),
                                      decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          color: i == slide
                                              ? Colors.white
                                              : Colors.white54)),
                                )),
                      ),
                    ),
                  ]),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: List.generate(
                items.length,
                (i) => TextButton(
                    onPressed: () => setState(() => slide = i),
                    child: Text('${i + 1}',
                        style: TextStyle(
                            color: i == slide ? red : Colors.grey,
                            fontWeight: FontWeight.bold)))),
          ),
        ],
      );

  Widget _categoryPage() => RefreshIndicator(
        onRefresh: loadCategories,
        child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              const Text('KATEGORIJE',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
              const SizedBox(height: 12),
              if (!backendReady)
                const SetupNotice()
              else if (categoryError != null)
                ErrorNotice(
                    title: 'Greška pri učitavanju kategorija',
                    details: categoryError!,
                    onRetry: loadCategories)
              else if (categories.isEmpty)
                const EmptyNotice(
                    text:
                        'Kategorije će se prikazati kada se učitaju iz portala.')
              else
                ...categories.map((name) => Card(
                      child: ListTile(
                        leading:
                            const Icon(Icons.folder_outlined, color: red),
                        title: Text(name,
                            style:
                                const TextStyle(fontWeight: FontWeight.bold)),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () {
                          final selected =
                              news.where((n) => n.category == name).toList();
                          Navigator.push(
                              context,
                              MaterialPageRoute(
                                  builder: (_) => CategoryNewsPage(
                                      title: name, items: selected)));
                        },
                      ),
                    )),
            ]),
      );
}

Widget _image(String url) {
  if (url.isEmpty) {
    return Container(
        color: const Color(0xFFE5E5E5),
        child: const Center(
            child: Icon(Icons.newspaper, size: 52, color: red)));
  }
  return Image.network(url,
      fit: BoxFit.cover,
      errorBuilder: (_, __, ___) => Container(
          color: const Color(0xFFE5E5E5),
          child: const Center(
              child: Icon(Icons.image_not_supported_outlined,
                  color: red, size: 40))));
}

class NewsCard extends StatelessWidget {
  final NewsItem item;
  final VoidCallback onTap;
  const NewsCard({super.key, required this.item, required this.onTap});
  @override
  Widget build(BuildContext context) => Card(
        margin: const EdgeInsets.only(bottom: 12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Row(children: [
            SizedBox(width: 118, height: 104, child: _image(item.imageUrl)),
            Expanded(
                child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(item.category.toUpperCase(),
                              style: const TextStyle(
                                  color: red,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w900)),
                          const SizedBox(height: 5),
                          Text(item.title,
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontWeight: FontWeight.w800, fontSize: 14)),
                          if (item.publishedAt != null) ...[
                            const SizedBox(height: 5),
                            Text(
                                '${item.publishedAt!.day}.${item.publishedAt!.month}.${item.publishedAt!.year}.',
                                style: const TextStyle(
                                    color: Colors.grey, fontSize: 11)),
                          ],
                        ]))),
          ]),
        ),
      );
}

class CategoryNewsPage extends StatelessWidget {
  final String title;
  final List<NewsItem> items;
  const CategoryNewsPage(
      {super.key, required this.title, required this.items});
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(title)),
        body: items.isEmpty
            ? const EmptyNotice(
                text: 'Trenutno nema objavljenih vijesti u ovoj kategoriji.')
            : ListView(
                padding: const EdgeInsets.all(16),
                children: items
                    .map((n) => NewsCard(
                        item: n,
                        onTap: () => Navigator.push(
                            context,
                            MaterialPageRoute(
                                builder: (_) => NewsDetailPage(item: n)))))
                    .toList()),
      );
}

class NewsDetailPage extends StatefulWidget {
  final NewsItem item;
  const NewsDetailPage({super.key, required this.item});
  @override
  State<NewsDetailPage> createState() => _NewsDetailPageState();
}

class _NewsDetailPageState extends State<NewsDetailPage> {
  final commentController = TextEditingController();
  List<Map<String, dynamic>> comments = [];
  bool loading = true, sending = false;
  bool approved = false;
  String? commentError;

  @override
  void initState() {
    super.initState();
    loadComments();
    checkApproval();
  }

  Future<void> checkApproval() async {
    if (!backendReady || db.auth.currentUser == null) {
      if (mounted) setState(() => approved = false);
      return;
    }
    try {
      final row = await db
          .from('profiles')
          .select('is_approved')
          .eq('id', db.auth.currentUser!.id)
          .maybeSingle();
      if (mounted) setState(() => approved = row?['is_approved'] == true);
    } catch (_) {
      if (mounted) setState(() => approved = false);
    }
  }

  Future<void> loadComments() async {
    if (!backendReady || widget.item.id.isEmpty) {
      if (mounted) setState(() => loading = false);
      return;
    }
    try {
      final data = await db
          .from('comments')
          .select('id, content, created_at')
          .eq('news_id', widget.item.id)
          .order('created_at', ascending: false);
      comments = (data as List)
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      commentError = null;
    } catch (e) {
      commentError = e.toString();
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> sendComment() async {
    final user = db.auth.currentUser;
    if (user == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Prijavite se da biste mogli komentarisati.')));
      return;
    }
    final content = commentController.text.trim();
    if (content.isEmpty) return;
    setState(() => sending = true);
    try {
      await db.from('comments').insert({
        'news_id': widget.item.id,
        'user_id': user.id,
        'content': content,
      });
      commentController.clear();
      await loadComments();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Komentar je objavljen.')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(
                'Komentar nije objavljen. Nalog mora biti odobren. Detalji: $e')));
      }
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  @override
  void dispose() {
    commentController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Bijelo Polje sajt')),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: AspectRatio(
                  aspectRatio: 16 / 9,
                  child: _image(widget.item.imageUrl))),
          const SizedBox(height: 14),
          Text(widget.item.category.toUpperCase(),
              style: const TextStyle(color: red, fontWeight: FontWeight.w900)),
          const SizedBox(height: 8),
          Text(widget.item.title,
              style:
                  const TextStyle(fontSize: 25, fontWeight: FontWeight.w900)),
          const SizedBox(height: 12),
          if (widget.item.summary.isNotEmpty)
            Text(widget.item.summary,
                style:
                    const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
          const SizedBox(height: 16),
          Text(widget.item.body,
              style: const TextStyle(fontSize: 16, height: 1.55)),
          const SizedBox(height: 28),
          const Divider(),
          const Text('KOMENTARI',
              style: TextStyle(fontSize: 19, fontWeight: FontWeight.w900)),
          const SizedBox(height: 10),
          if (db.auth.currentUser == null)
            const Text('Za komentarisanje se prijavite na svoj nalog.')
          else if (!approved)
            const Text(
                'Vaš nalog još nije odobren. Komentarisanje će biti omogućeno nakon odobrenja administratora.')
          else ...[
            TextField(
              controller: commentController,
              minLines: 2,
              maxLines: 5,
              maxLength: 3000,
              decoration: const InputDecoration(
                  labelText: 'Napišite komentar',
                  border: OutlineInputBorder()),
            ),
            const SizedBox(height: 8),
            SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                    onPressed: sending ? null : sendComment,
                    icon: const Icon(Icons.send),
                    label: Text(sending ? 'Slanje...' : 'Pošalji komentar'))),
          ],
          const SizedBox(height: 12),
          if (loading)
            const Center(child: CircularProgressIndicator())
          else if (commentError != null)
            Text('Komentari nijesu učitani: $commentError')
          else if (comments.isEmpty)
            const Text('Još nema komentara.')
          else
            ...comments.map((c) {
              final date = DateTime.tryParse('${c['created_at'] ?? ''}');
              return Card(
                  child: ListTile(
                leading: const CircleAvatar(
                    child: Icon(Icons.person_outline)),
                title: const Text('Čitalac',
                    style: TextStyle(fontWeight: FontWeight.bold)),
                subtitle: Text('${c['content'] ?? ''}'),
                trailing: date == null
                    ? null
                    : Text('${date.day}.${date.month}.${date.year}.',
                        style: const TextStyle(fontSize: 10)),
              ));
            }),
        ]),
      );
}

class MediaPage extends StatelessWidget {
  final bool video;
  const MediaPage({super.key, required this.video});
  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(
                  video
                      ? Icons.video_library_outlined
                      : Icons.photo_library_outlined,
                  size: 64,
                  color: red),
              const SizedBox(height: 12),
              Text(video ? 'Video galerija' : 'Foto galerija',
                  style: const TextStyle(
                      fontSize: 22, fontWeight: FontWeight.w900)),
              const SizedBox(height: 8),
              const Text(
                  'Galerija će prikazivati albume i snimke koje administrator i novinari dodaju kroz administraciju.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.black54)),
            ])),
      );
}

class AuthPage extends StatefulWidget {
  const AuthPage({super.key});
  @override
  State<AuthPage> createState() => _AuthPageState();
}

class _AuthPageState extends State<AuthPage> {
  final email = TextEditingController();
  final password = TextEditingController();
  bool busy = false, registerMode = false;
  String? message, error;

  @override
  void dispose() {
    email.dispose();
    password.dispose();
    super.dispose();
  }

  Future<Map<String, dynamic>?> profile() async {
    final user = db.auth.currentUser;
    if (user == null) return null;
    return await db.from('profiles').select('role, is_approved')
        .eq('id', user.id).maybeSingle();
  }

  Future<void> submit() async {
    if (!backendReady) {
      setState(() => error = 'Supabase nije podešen.');
      return;
    }
    if (email.text.trim().isEmpty || password.text.length < 6) {
      setState(() => error = 'Unesite e-mail i lozinku od najmanje 6 znakova.');
      return;
    }
    setState(() {
      busy = true;
      error = null;
      message = null;
    });
    try {
      if (registerMode) {
        final response = await db.auth.signUp(
            email: email.text.trim(), password: password.text);
        if (response.user == null) {
          throw Exception('Registracija nije završena.');
        }
        if (response.session == null) {
          message =
              'Registracija je primljena. Provjerite e-mail ako je potvrda uključena. Nakon potvrde nalog čeka odobrenje administratora.';
        } else {
          message =
              'Registracija je uspješna. Nalog čeka odobrenje administratora.';
          await db.auth.signOut();
        }
      } else {
        await db.auth.signInWithPassword(
            email: email.text.trim(), password: password.text);
        final p = await profile();
        if (p == null) {
          await db.auth.signOut();
          throw Exception('Profil korisnika nije pronađen.');
        }
        final role = '${p['role'] ?? 'reader'}';
        final isApproved = p['is_approved'] == true;
        if (!isApproved) {
          await db.auth.signOut();
          message =
              'Nalog još nije odobren. Sačekajte odobrenje administratora.';
        } else if (role == 'admin' || role == 'journalist') {
          if (!mounted) return;
          Navigator.pushReplacement(context,
              MaterialPageRoute(builder: (_) => const AdminDashboard()));
        } else {
          if (!mounted) return;

ScaffoldMessenger.of(context).showSnackBar(
  const SnackBar(
    content: Text('Prijava je uspješna. Sada možete komentarisati vijesti.'),
  ),
);

Navigator.pushReplacement(
  context,
  MaterialPageRoute(builder: (_) => const HomePage()),
);
        }
      }
    } catch (e) {
      error = 'Greška: $e';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> signOut() async {
    await db.auth.signOut();
    if (mounted) setState(() => message = 'Odjavljeni ste.');
  }

  @override
  Widget build(BuildContext context) => ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Card(
              child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(children: [
                    const Icon(Icons.account_circle_outlined,
                        size: 54, color: red),
                    const SizedBox(height: 8),
                    Text(registerMode ? 'Registracija čitaoca' : 'Prijava',
                        style: const TextStyle(
                            fontSize: 23, fontWeight: FontWeight.w900)),
                    const SizedBox(height: 18),
                    TextField(
                        controller: email,
                        keyboardType: TextInputType.emailAddress,
                        decoration: const InputDecoration(
                            labelText: 'E-mail',
                            border: OutlineInputBorder())),
                    const SizedBox(height: 12),
                    TextField(
                        controller: password,
                        obscureText: true,
                        decoration: const InputDecoration(
                            labelText: 'Lozinka (najmanje 6 znakova)',
                            border: OutlineInputBorder())),
                    if (error != null)
                      Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: Text(error!,
                              style: const TextStyle(color: red))),
                    if (message != null)
                      Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: Text(message!,
                              style: const TextStyle(color: Colors.green))),
                    const SizedBox(height: 16),
                    SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                            onPressed: busy ? null : submit,
                            child: Text(busy
                                ? 'Sačekajte...'
                                : registerMode
                                    ? 'Registruj se'
                                    : 'Prijavi se'))),
                    TextButton(
                        onPressed: busy
                            ? null
                            : () => setState(() {
                                  registerMode = !registerMode;
                                  error = null;
                                  message = null;
                                }),
                        child: Text(registerMode
                            ? 'Već imate nalog? Prijavite se'
                            : 'Nemate nalog? Registrujte se')),
                    if (backendReady && db.auth.currentUser != null)
                      TextButton(
                          onPressed: signOut, child: const Text('Odjavi se')),
                    const SizedBox(height: 8),
                    const Text(
                        'Novi čitaoci čekaju odobrenje administratora prije komentarisanja. Administratori i novinari se prijavljuju postojećim nalozima.',
                        textAlign: TextAlign.center,
                        style:
                            TextStyle(fontSize: 12, color: Colors.black54)),
                  ]))),
        ],
      );
}

class AdminDashboard extends StatefulWidget {
  const AdminDashboard({super.key});
  @override
  State<AdminDashboard> createState() => _AdminDashboardState();
}

class _AdminDashboardState extends State<AdminDashboard> {
  final title = TextEditingController(),
      summary = TextEditingController(),
      body = TextEditingController(),
      image = TextEditingController();
  bool saving = false, isAdmin = false, checking = true, usersLoading = false;
  String category = '';
  List<String> categories = [];
  List<Map<String, dynamic>> pendingUsers = [];
  String? adminError;

  @override
  void initState() {
    super.initState();
    verifyStaff();
    loadCategories();
  }

  Future<void> verifyStaff() async {
    try {
      final user = db.auth.currentUser;
      if (user == null) throw Exception('Nijeste prijavljeni.');
      final p = await db.from('profiles').select('role, is_approved')
          .eq('id', user.id).maybeSingle();
      final role = '${p?['role'] ?? ''}';
      final approved = p?['is_approved'] == true;
      if (!approved || (role != 'admin' && role != 'journalist')) {
        await db.auth.signOut();
        throw Exception('Nemate dozvolu za administraciju.');
      }
      isAdmin = role == 'admin';
      if (isAdmin) await loadPendingUsers();
    } catch (e) {
      adminError = '$e';
    } finally {
      if (mounted) setState(() => checking = false);
    }
  }

  Future<void> loadPendingUsers() async {
    setState(() => usersLoading = true);
    try {
      final data = await db.from('profiles').select('id, role, is_approved')
          .eq('role', 'reader').eq('is_approved', false);
      pendingUsers = (data as List)
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    } catch (e) {
      adminError = 'Učitavanje korisnika nije uspjelo: $e';
    } finally {
      if (mounted) setState(() => usersLoading = false);
    }
  }

  Future<void> approve(String id) async {
    try {
      await db.rpc('approve_reader', params: {'target_user_id': id});
      await loadPendingUsers();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Čitalac je odobren.')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Odobravanje nije uspjelo: $e')));
      }
    }
  }

  Future<void> loadCategories() async {
    try {
      final data = await db.from('categories').select('name').order('name');
      if (!mounted) return;
      setState(() {
        categories = (data as List)
            .map((e) => '${e['name']}')
            .where((v) => v.isNotEmpty)
            .toList();
        if (categories.isNotEmpty && !categories.contains(category)) {
          category = categories.first;
        }
      });
    } catch (_) {}
  }

  Future<void> save() async {
    if (title.text.trim().isEmpty ||
        body.text.trim().isEmpty ||
        category.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Unesite naslov, tekst i izaberite kategoriju.')));
      return;
    }
    setState(() => saving = true);
    try {
      await db.from('news').insert({
        'title': title.text.trim(),
        'summary': summary.text.trim(),
        'content': body.text.trim(),
        'image_url': image.text.trim(),
        'category': category,
        'is_published': true,
        'author_id': db.auth.currentUser!.id,
        'published_at': DateTime.now().toIso8601String(),
      });
      title.clear();
      summary.clear();
      body.clear();
      image.clear();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Vijest je objavljena.')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Objava nije uspjela: $e')));
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  void dispose() {
    title.dispose();
    summary.dispose();
    body.dispose();
    image.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (checking) {
      return const Scaffold(
          body: Center(child: CircularProgressIndicator()));
    }
    if (adminError != null) {
      return Scaffold(
          appBar: AppBar(title: const Text('Administracija')),
          body: Center(
              child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Text(adminError!))));
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('Administracija'),
        actions: [
          IconButton(
              onPressed: () async {
                await db.auth.signOut();
                if (mounted) Navigator.pop(context);
              },
              icon: const Icon(Icons.logout)),
        ],
      ),
      body: ListView(padding: const EdgeInsets.all(18), children: [
        if (isAdmin) ...[
          const Text('ZAHTJEVI ZA ODOBRENJE',
              style: TextStyle(fontSize: 19, fontWeight: FontWeight.w900)),
          const SizedBox(height: 8),
          if (usersLoading)
            const Center(child: CircularProgressIndicator())
          else if (pendingUsers.isEmpty)
            const Text('Nema novih zahtjeva za odobrenje.')
          else
            ...pendingUsers.map((u) => Card(
                    child: ListTile(
                  leading: const Icon(Icons.person_outline, color: red),
                  title: Text('Čitalac • ${u['id']}'),
                  subtitle: const Text('Čeka odobrenje'),
                  trailing: FilledButton(
                      onPressed: () => approve('${u['id']}'),
                      child: const Text('Odobri')),
                ))),
          TextButton.icon(
              onPressed: loadPendingUsers,
              icon: const Icon(Icons.refresh),
              label: const Text('Osvježi zahtjeve')),
          const Divider(height: 30),
        ],
        const Text('Nova vijest',
            style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900)),
        const SizedBox(height: 16),
        TextField(
            controller: title,
            decoration: const InputDecoration(
                labelText: 'Naslov vijesti', border: OutlineInputBorder())),
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
            value: categories.contains(category) ? category : null,
            decoration: const InputDecoration(
                labelText: 'Kategorija', border: OutlineInputBorder()),
            items: categories
                .map((v) => DropdownMenuItem(value: v, child: Text(v)))
                .toList(),
            onChanged: categories.isEmpty
                ? null
                : (v) => setState(() => category = v ?? category)),
        if (categories.isEmpty)
          const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text('Nema učitanih kategorija. Provjerite tabelu categories.',
                  style: TextStyle(color: red, fontSize: 12))),
        const SizedBox(height: 12),
        TextField(
            controller: summary,
            maxLines: 2,
            decoration: const InputDecoration(
                labelText: 'Kratak opis', border: OutlineInputBorder())),
        const SizedBox(height: 12),
        TextField(
            controller: image,
            decoration: const InputDecoration(
                labelText: 'URL naslovne fotografije',
                border: OutlineInputBorder())),
        const SizedBox(height: 12),
        TextField(
            controller: body,
            minLines: 8,
            maxLines: 16,
            decoration: const InputDecoration(
                labelText: 'Tekst vijesti',
                alignLabelWithHint: true,
                border: OutlineInputBorder())),
        const SizedBox(height: 16),
        FilledButton.icon(
            onPressed: saving ? null : save,
            icon: const Icon(Icons.publish),
            label: Text(saving ? 'Objavljivanje...' : 'Objavi vijest')),
      ]),
    );
  }
}

class NewsSearch extends SearchDelegate {
  final List<NewsItem> items;
  NewsSearch(this.items);
  @override
  List<Widget>? buildActions(BuildContext context) => [
        IconButton(onPressed: () => query = '', icon: const Icon(Icons.clear))
      ];
  @override
  Widget? buildLeading(BuildContext context) => IconButton(
      onPressed: () => close(context, null),
      icon: const Icon(Icons.arrow_back));
  @override
  Widget buildResults(BuildContext context) => _results(context);
  @override
  Widget buildSuggestions(BuildContext context) => _results(context);
  Widget _results(BuildContext context) {
    final found = items
        .where((n) => n.title.toLowerCase().contains(query.toLowerCase()))
        .toList();
    return ListView(
        children: found
            .map((n) => ListTile(
                  title: Text(n.title),
                  subtitle: Text(n.category),
                  onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                          builder: (_) => NewsDetailPage(item: n))),
                ))
            .toList());
  }
}

class SetupNotice extends StatelessWidget {
  const SetupNotice({super.key});
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: Colors.black12)),
        child: const Column(children: [
          Icon(Icons.cloud_off, color: red, size: 38),
          SizedBox(height: 8),
          Text('Povezivanje portala je sljedeći korak',
              style: TextStyle(fontWeight: FontWeight.bold)),
          SizedBox(height: 5),
          Text(
              'Kada se podesi baza podataka, ovdje će se automatski prikazivati četiri najnovije vijesti.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.black54)),
        ]),
      );
}

class ErrorNotice extends StatelessWidget {
  final String title, details;
  final VoidCallback onRetry;
  const ErrorNotice(
      {super.key,
      required this.title,
      required this.details,
      required this.onRetry});
  @override
  Widget build(BuildContext context) => Card(
        color: const Color(0xFFFFF3F3),
        child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: const TextStyle(
                          color: red, fontWeight: FontWeight.w900)),
                  const SizedBox(height: 8),
                  SelectableText(details,
                      style: const TextStyle(fontSize: 12)),
                  const SizedBox(height: 8),
                  Align(
                      alignment: Alignment.centerRight,
                      child: TextButton.icon(
                          onPressed: onRetry,
                          icon: const Icon(Icons.refresh),
                          label: const Text('Pokušaj ponovo'))),
                ])),
      );
}

class EmptyNotice extends StatelessWidget {
  final String text;
  const EmptyNotice({super.key, required this.text});
  @override
  Widget build(BuildContext context) => Padding(
      padding: const EdgeInsets.all(20),
      child: Center(
          child: Text(text,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.black54))));
}
