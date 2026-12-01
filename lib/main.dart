import 'dart:io';

import 'package:excel/excel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:share_plus/share_plus.dart';
import 'package:sqflite/sqflite.dart';

void main() => runApp(const InvoiceApp());

class InvoiceApp extends StatefulWidget {
  const InvoiceApp({super.key});

  @override
  State<InvoiceApp> createState() => _InvoiceAppState();
}

class _InvoiceAppState extends State<InvoiceApp> {
  Locale _locale = const Locale('ar');

  void _toggleLanguage() => setState(() {
        _locale = Locale(_locale.languageCode == 'ar' ? 'en' : 'ar');
      });

  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        title: _locale.languageCode == 'ar' ? 'الفواتير والمستحقات' : 'Invoices & Dues',
        locale: _locale,
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xff176b63)),
          useMaterial3: true,
          inputDecorationTheme: const InputDecorationTheme(border: OutlineInputBorder()),
        ),
        home: InvoiceHome(onToggleLanguage: _toggleLanguage),
      );
}

class Invoice {
  const Invoice({
    this.id,
    required this.customer,
    required this.phone,
    required this.description,
    required this.amount,
    required this.dueDate,
    required this.isPaid,
  });

  final int? id;
  final String customer;
  final String phone;
  final String description;
  final double amount;
  final String dueDate;
  final bool isPaid;

  Map<String, Object?> toMap() => {
        'id': id,
        'customer': customer,
        'phone': phone,
        'description': description,
        'amount': amount,
        'due_date': dueDate,
        'is_paid': isPaid ? 1 : 0,
      };

  factory Invoice.fromMap(Map<String, Object?> row) => Invoice(
        id: row['id'] as int,
        customer: row['customer'] as String,
        phone: row['phone'] as String,
        description: row['description'] as String,
        amount: (row['amount'] as num).toDouble(),
        dueDate: row['due_date'] as String,
        isPaid: row['is_paid'] == 1,
      );
}

class InvoiceDatabase {
  InvoiceDatabase._();
  static final InvoiceDatabase instance = InvoiceDatabase._();
  Database? _database;

  Future<Database> get database async {
    if (_database != null) return _database!;
    final dbPath = await getDatabasesPath();
    _database = await openDatabase(
      p.join(dbPath, 'invoices.db'),
      version: 1,
      onCreate: (db, version) => db.execute('''
        CREATE TABLE invoices (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          customer TEXT NOT NULL,
          phone TEXT NOT NULL,
          description TEXT NOT NULL,
          amount REAL NOT NULL,
          due_date TEXT NOT NULL,
          is_paid INTEGER NOT NULL DEFAULT 0
        )
      '''),
    );
    return _database!;
  }

  Future<List<Invoice>> all() async {
    final rows = await (await database).query('invoices', orderBy: 'due_date ASC');
    return rows.map(Invoice.fromMap).toList();
  }

  Future<void> save(Invoice invoice) async {
    final db = await database;
    if (invoice.id == null) {
      await db.insert('invoices', invoice.toMap(),
          conflictAlgorithm: ConflictAlgorithm.replace);
    } else {
      await db.update('invoices', invoice.toMap(),
          where: 'id = ?', whereArgs: [invoice.id]);
    }
  }

  Future<void> delete(int id) async =>
      (await database).delete('invoices', where: 'id = ?', whereArgs: [id]);
}

class InvoiceHome extends StatefulWidget {
  const InvoiceHome({super.key, required this.onToggleLanguage});
  final VoidCallback onToggleLanguage;

  @override
  State<InvoiceHome> createState() => _InvoiceHomeState();
}

class _InvoiceHomeState extends State<InvoiceHome> {
  List<Invoice> _invoices = [];
  bool _loading = true;
  bool _showUnpaidOnly = false;

  bool get _isArabic => Localizations.localeOf(context).languageCode == 'ar';
  String t(String ar, String en) => _isArabic ? ar : en;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final items = await InvoiceDatabase.instance.all();
    if (!mounted) return;
    setState(() {
      _invoices = items;
      _loading = false;
    });
  }

  Future<void> _addInvoice() async {
    final result = await showDialog<Invoice>(
      context: context,
      builder: (_) => InvoiceForm(isArabic: _isArabic),
    );
    if (result != null) {
      await InvoiceDatabase.instance.save(result);
      await _reload();
    }
  }

  Future<void> _togglePaid(Invoice invoice) async {
    await InvoiceDatabase.instance.save(Invoice(
      id: invoice.id,
      customer: invoice.customer,
      phone: invoice.phone,
      description: invoice.description,
      amount: invoice.amount,
      dueDate: invoice.dueDate,
      isPaid: !invoice.isPaid,
    ));
    await _reload();
  }

  Future<void> _remove(Invoice invoice) async {
    await InvoiceDatabase.instance.delete(invoice.id!);
    await _reload();
  }

  Future<void> _exportExcel() async {
    final excel = Excel.createExcel();
    final sheet = excel['Invoices'];
    sheet.appendRow(['Customer', 'Phone', 'Description', 'Amount', 'Due date', 'Status']
        .map((value) => TextCellValue(value)).toList());
    for (final item in _invoices) {
      sheet.appendRow([
        TextCellValue(item.customer),
        TextCellValue(item.phone),
        TextCellValue(item.description),
        DoubleCellValue(item.amount),
        TextCellValue(item.dueDate),
        TextCellValue(item.isPaid ? 'Paid' : 'Unpaid'),
      ]);
    }
    final bytes = excel.save();
    if (bytes == null) return;
    final file = await _writeExport('invoices.xlsx', bytes);
    await Share.shareXFiles([XFile(file.path)], text: t('تقرير الفواتير', 'Invoices report'));
  }

  Future<void> _exportPdf() async {
    final document = pw.Document();
    document.addPage(pw.MultiPage(
      build: (_) => [
        pw.Header(level: 0, child: pw.Text('Invoices & Dues')),
        pw.TableHelper.fromTextArray(
          headers: ['Customer', 'Phone', 'Description', 'Amount', 'Due date', 'Status'],
          data: _invoices
              .map((item) => [
                    item.customer,
                    item.phone,
                    item.description,
                    item.amount.toStringAsFixed(2),
                    item.dueDate,
                    item.isPaid ? 'Paid' : 'Unpaid',
                  ])
              .toList(),
        ),
      ],
    ));
    final file = await _writeExport('invoices.pdf', await document.save());
    await Share.shareXFiles([XFile(file.path)], text: t('تقرير الفواتير', 'Invoices report'));
  }

  Future<File> _writeExport(String name, List<int> bytes) async {
    final directory = await getTemporaryDirectory();
    final file = File(p.join(directory.path, name));
    return file.writeAsBytes(bytes, flush: true);
  }

  @override
  Widget build(BuildContext context) {
    final visible = _showUnpaidOnly
        ? _invoices.where((invoice) => !invoice.isPaid).toList()
        : _invoices;
    final outstanding = _invoices
        .where((invoice) => !invoice.isPaid)
        .fold<double>(0, (total, invoice) => total + invoice.amount);
    return Scaffold(
      appBar: AppBar(
        title: Text(t('الفواتير والمستحقات', 'Invoices & Dues')),
        actions: [
          PopupMenuButton<String>(
            onSelected: (value) => value == 'excel' ? _exportExcel() : _exportPdf(),
            itemBuilder: (_) => [
              PopupMenuItem(value: 'excel', child: Text(t('تصدير Excel', 'Export Excel'))),
              PopupMenuItem(value: 'pdf', child: Text(t('تصدير PDF', 'Export PDF'))),
            ],
          ),
          IconButton(
            tooltip: t('تغيير اللغة', 'Change language'),
            onPressed: widget.onToggleLanguage,
            icon: const Icon(Icons.language),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                  child: Card(
                    color: Theme.of(context).colorScheme.primaryContainer,
                    child: Padding(
                      padding: const EdgeInsets.all(18),
                      child: Row(
                        children: [
                          const Icon(Icons.account_balance_wallet_outlined, size: 34),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(t('إجمالي المستحقات غير المدفوعة', 'Total outstanding')),
                                const SizedBox(height: 4),
                                Text('${outstanding.toStringAsFixed(2)}',
                                    style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                                          fontWeight: FontWeight.bold,
                                        )),
                              ],
                            ),
                          ),
                          Text(t('عدد الفواتير: ${_invoices.length}', 'Invoices: ${_invoices.length}')),
                        ],
                      ),
                    ),
                  ),
                ),
                SwitchListTile(
                  title: Text(t('عرض غير المدفوع فقط', 'Show unpaid only')),
                  value: _showUnpaidOnly,
                  onChanged: (value) => setState(() => _showUnpaidOnly = value),
                ),
                Expanded(
                  child: visible.isEmpty
                      ? Center(child: Text(t('لا توجد فواتير بعد. أضف فاتورتك الأولى.', 'No invoices yet. Add your first invoice.')))
                      : ListView.builder(
                          padding: const EdgeInsets.fromLTRB(12, 0, 12, 90),
                          itemCount: visible.length,
                          itemBuilder: (context, index) {
                            final invoice = visible[index];
                            return Card(
                              child: ListTile(
                                leading: CircleAvatar(
                                  child: Icon(invoice.isPaid ? Icons.check : Icons.receipt_long),
                                ),
                                title: Text(invoice.customer,
                                    style: const TextStyle(fontWeight: FontWeight.w600)),
                                subtitle: Text('${invoice.description}\n${invoice.phone} • ${invoice.dueDate}\n${invoice.amount.toStringAsFixed(2)}  ·  ${invoice.isPaid ? t('مدفوعة', 'Paid') : t('غير مدفوعة', 'Unpaid')}'),
                                isThreeLine: true,
                                trailing: PopupMenuButton<String>(
                                  onSelected: (value) {
                                    if (value == 'paid') _togglePaid(invoice);
                                    if (value == 'delete') _remove(invoice);
                                  },
                                  itemBuilder: (_) => [
                                    PopupMenuItem(value: 'paid', child: Text(invoice.isPaid ? t('تحديد كغير مدفوعة', 'Mark unpaid') : t('تحديد كمدفوعة', 'Mark paid'))),
                                    PopupMenuItem(value: 'delete', child: Text(t('حذف', 'Delete'))),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _addInvoice,
        icon: const Icon(Icons.add),
        label: Text(t('إضافة فاتورة', 'Add invoice')),
      ),
    );
  }
}

class InvoiceForm extends StatefulWidget {
  const InvoiceForm({super.key, required this.isArabic});
  final bool isArabic;

  @override
  State<InvoiceForm> createState() => _InvoiceFormState();
}

class _InvoiceFormState extends State<InvoiceForm> {
  final _formKey = GlobalKey<FormState>();
  final _customer = TextEditingController();
  final _phone = TextEditingController();
  final _description = TextEditingController();
  final _amount = TextEditingController();
  DateTime _dueDate = DateTime.now();

  String t(String ar, String en) => widget.isArabic ? ar : en;

  @override
  void dispose() {
    _customer.dispose();
    _phone.dispose();
    _description.dispose();
    _amount.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final date = await showDatePicker(
      context: context,
      initialDate: _dueDate,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (date != null) setState(() => _dueDate = date);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(t('فاتورة جديدة', 'New invoice')),
        content: Form(
          key: _formKey,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              _field(_customer, t('اسم العميل', 'Customer name')),
              const SizedBox(height: 12),
              TextFormField(
                controller: _phone,
                keyboardType: TextInputType.phone,
                decoration: InputDecoration(labelText: t('رقم الهاتف', 'Phone number')),
              ),
              const SizedBox(height: 12),
              _field(_description, t('وصف الفاتورة', 'Description')),
              const SizedBox(height: 12),
              TextFormField(
                controller: _amount,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(labelText: t('المبلغ', 'Amount')),
                validator: (value) => double.tryParse(value ?? '') == null
                    ? t('أدخل مبلغاً صحيحاً', 'Enter a valid amount')
                    : null,
              ),
              const SizedBox(height: 12),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.calendar_month),
                title: Text(t('تاريخ الاستحقاق', 'Due date')),
                subtitle: Text(_dueDate.toIso8601String().substring(0, 10)),
                onTap: _pickDate,
              ),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(t('إلغاء', 'Cancel'))),
          FilledButton(
            onPressed: () {
              if (!_formKey.currentState!.validate()) return;
              Navigator.pop(
                context,
                Invoice(
                  customer: _customer.text.trim(),
                  phone: _phone.text.trim(),
                  description: _description.text.trim(),
                  amount: double.parse(_amount.text.trim()),
                  dueDate: _dueDate.toIso8601String().substring(0, 10),
                  isPaid: false,
                ),
              );
            },
            child: Text(t('حفظ', 'Save')),
          ),
        ],
      );

  Widget _field(TextEditingController controller, String label) => TextFormField(
        controller: controller,
        decoration: InputDecoration(labelText: label),
        validator: (value) => value == null || value.trim().isEmpty
            ? t('هذا الحقل مطلوب', 'This field is required')
            : null,
      );
}
