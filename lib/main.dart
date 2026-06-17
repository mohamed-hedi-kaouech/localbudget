import 'dart:convert';
import 'dart:math';

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  runApp(const BudgetApp());
}

class BudgetApp extends StatelessWidget {
  const BudgetApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Local Budget',
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF1E88E5),
          brightness: Brightness.light,
        ),
      ),
      home: const BudgetHomePage(),
    );
  }
}

class BudgetHomePage extends StatefulWidget {
  const BudgetHomePage({super.key});

  @override
  State<BudgetHomePage> createState() => _BudgetHomePageState();
}

class _BudgetHomePageState extends State<BudgetHomePage> {
  int _selectedIndex = 0;
  final _amountController = TextEditingController();
  final _titleController = TextEditingController();
  final _noteController = TextEditingController();
  final _budgetController = TextEditingController(text: '1000');

  final List<String> _categories = [
    'Food',
    'Shopping',
    'Bills',
    'Transport',
    'Entertainment',
    'Health',
    'Other'
  ];
  String _selectedCategory = 'Food';
  DateTime _selectedDate = DateTime.now();
  List<Expense> _expenses = [];
  bool _isLoading = true;
  String _scanStatus = '';

  @override
  void initState() {
    super.initState();
    _loadExpenses();
  }

  Future<void> _loadExpenses() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('expenses');
    final parsed = <Expense>[];

    if (raw != null && raw.isNotEmpty) {
      final decoded = jsonDecode(raw) as List<dynamic>;
      for (final item in decoded) {
        parsed.add(Expense.fromJson(item as Map<String, dynamic>));
      }
    }

    setState(() {
      _expenses = parsed;
      _isLoading = false;
    });
  }

  Future<void> _saveExpenses() async {
    final prefs = await SharedPreferences.getInstance();
    final payload = jsonEncode(_expenses.map((e) => e.toJson()).toList());
    await prefs.setString('expenses', payload);
  }

  void _addExpense() {
    final amountText = _amountController.text.trim();
    final titleText = _titleController.text.trim();
    if (amountText.isEmpty || titleText.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please add a title and amount.')),
      );
      return;
    }

    final amount = double.tryParse(amountText);
    if (amount == null || amount <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Amount must be a valid positive number.')),
      );
      return;
    }

    final expense = Expense(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      title: titleText,
      amount: amount,
      category: _selectedCategory,
      date: _selectedDate,
      note: _noteController.text.trim(),
      source: 'Manual',
    );

    setState(() {
      _expenses.add(expense);
      _expenses.sort((a, b) => b.date.compareTo(a.date));
      _amountController.clear();
      _titleController.clear();
      _noteController.clear();
      _selectedDate = DateTime.now();
      _selectedCategory = 'Food';
      _selectedIndex = 0;
    });

    _saveExpenses();
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime(now.year - 1),
      lastDate: now,
    );
    if (picked != null) {
      setState(() => _selectedDate = picked);
    }
  }

  Future<void> _scanReceipt() async {
    final picker = ImagePicker();
    final picked = await picker.pickImage(
      source: ImageSource.camera,
      preferredCameraDevice: CameraDevice.rear,
      imageQuality: 85,
    );
    if (picked == null) return;

    setState(() => _scanStatus = 'Reading receipt…');
    final inputImage = InputImage.fromFilePath(picked.path);
    final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
    final visionText = await recognizer.processImage(inputImage);
    await recognizer.close();

    final text = visionText.text;
    final parsed = _parseReceiptText(text);
    setState(() {
      _scanStatus = 'Receipt processed';
      _titleController.text = parsed.title.isNotEmpty ? parsed.title : 'Scanned Purchase';
      _amountController.text = parsed.amount.toStringAsFixed(2);
      _selectedCategory = parsed.category;
      _selectedDate = DateTime.now();
      _noteController.text = parsed.note;
    });

    if (parsed.amount > 0) {
      _addExpense();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('OCR found text, but no total amount was detected.')),
      );
    }
  }

  ReceiptParseResult _parseReceiptText(String text) {
    final normalized = text.replaceAll(RegExp(r'\s+'), ' ');
    final lower = normalized.toLowerCase();

    final totalPatterns = [
      RegExp(
        r'(?:grand|net|total|amount due|payable)\s*[:=]?\s*([0-9]+(?:[.,][0-9]{2})?)',
        caseSensitive: false,
      ),
      RegExp(
        r'([0-9]+(?:[.,][0-9]{2}))\s*(?:total|due|balance)',
        caseSensitive: false,
      ),
      RegExp(
        r'\btotal\b[^\n]{0,20}?([0-9]+(?:[.,][0-9]{2}))',
        caseSensitive: false,
      ),
    ];

    double? amount;
    for (final pattern in totalPatterns) {
      final match = pattern.firstMatch(normalized);
      if (match != null) {
        final value = match.group(1)?.replaceAll(',', '.');
        amount = double.tryParse(value ?? '');
        if (amount != null) break;
      }
    }

    String title = '';
    final lines = normalized.split('\n');
    final firstLine = lines.firstWhere(
      (line) => line.trim().isNotEmpty,
      orElse: () => '',
    );
    final merchantMatch = RegExp(
      r'^[A-Z][A-Za-z&\-\. ]{2,}$',
      multiLine: true,
    ).firstMatch(firstLine);
    if (merchantMatch != null) {
      title = merchantMatch.group(0)!.trim();
    }

    final note = text.trim().split('\n').take(3).join(' ');
    String category = 'Other';
    if (lower.contains('restaurant') || lower.contains('cafe') || lower.contains('food')) {
      category = 'Food';
    } else if (lower.contains('fuel') ||
        lower.contains('gas') ||
        lower.contains('taxi') ||
        lower.contains('bus')) {
      category = 'Transport';
    } else if (lower.contains('market') ||
        lower.contains('shop') ||
        lower.contains('store')) {
      category = 'Shopping';
    }

    return ReceiptParseResult(
      title: title,
      amount: amount ?? 0,
      category: category,
      note: note,
    );
  }

  double _getTotalSpent() {
    return _expenses.fold<double>(0, (sum, expense) => sum + expense.amount);
  }

  double _getMonthlyBudget() {
    final value = double.tryParse(_budgetController.text) ?? 0;
    return value;
  }

  Map<String, double> _getCategoryTotals() {
    final totals = <String, double>{};
    for (final expense in _expenses) {
      totals.update(
        expense.category,
        (value) => value + expense.amount,
        ifAbsent: () => expense.amount,
      );
    }
    return totals;
  }

  List<Expense> _getRecentExpenses() {
    final list = List<Expense>.from(_expenses);
    list.sort((a, b) => b.date.compareTo(a.date));
    return list.take(8).toList();
  }

  @override
  Widget build(BuildContext context) {
    final totalSpent = _getTotalSpent();
    final budget = _getMonthlyBudget();
    final remaining = budget - totalSpent;
    final categoryTotals = _getCategoryTotals();
    final recent = _getRecentExpenses();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Local Budget'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: _loadExpenses,
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : IndexedStack(
              index: _selectedIndex,
              children: [
                _buildQuickAddTab(totalSpent, budget, remaining),
                _buildDashboardTab(totalSpent, budget, remaining, categoryTotals),
                _buildHistoryTab(recent),
              ],
            ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _selectedIndex,
        onDestinationSelected: (index) => setState(() => _selectedIndex = index),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.add_circle_outline), label: 'Add'),
          NavigationDestination(icon: Icon(Icons.analytics_outlined), label: 'Dashboard'),
          NavigationDestination(icon: Icon(Icons.history), label: 'History'),
        ],
      ),
    );
  }

  Widget _buildQuickAddTab(double totalSpent, double budget, double remaining) {
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'This month',
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: _statTile('Spent', '\$${totalSpent.toStringAsFixed(2)}'),
                        ),
                        Expanded(
                          child: _statTile('Left', '\$${remaining.toStringAsFixed(2)}'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _amountController,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'Amount',
                prefixText: '\$',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _titleController,
              decoration: const InputDecoration(
                labelText: 'Description',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _pickDate,
                    icon: const Icon(Icons.calendar_today),
                    label: Text(DateFormat('MMM d, yyyy').format(_selectedDate)),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: DropdownButtonFormField<String>(
                    value: _selectedCategory,
                    items: _categories.map((category) {
                      return DropdownMenuItem(
                        value: category,
                        child: Text(category),
                      );
                    }).toList(),
                    onChanged: (value) => setState(() => _selectedCategory = value ?? 'Other'),
                    decoration: const InputDecoration(
                      labelText: 'Category',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _noteController,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: 'Note (optional)',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: _addExpense,
                child: const Text('Save Expense'),
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _scanReceipt,
                icon: const Icon(Icons.camera_alt),
                label: const Text('Scan receipt'),
              ),
            ),
            if (_scanStatus.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                _scanStatus,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ],
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  children: [
                    const Icon(Icons.storage_outlined),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'Everything is stored locally on this device only. No cloud sync or external backend.',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDashboardTab(
    double totalSpent,
    double budget,
    double remaining,
    Map<String, double> categoryTotals,
  ) {
    final usage = budget == 0 ? 0.0 : min(totalSpent / budget, 1.0);
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Monthly budget',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _budgetController,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                      labelText: 'Budget',
                      prefixText: '\$',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                ElevatedButton(
                  onPressed: () => setState(() {}),
                  child: const Text('Update'),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    SizedBox(
                      height: 180,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          SizedBox(
                            height: 180,
                            width: 180,
                            child: CircularProgressIndicator(
                              value: usage,
                              strokeWidth: 16,
                              backgroundColor: Colors.grey.shade200,
                            ),
                          ),
                          Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                '\$${totalSpent.toStringAsFixed(0)}',
                                style: Theme.of(context).textTheme.headlineMedium,
                              ),
                              Text('of \$${budget.toStringAsFixed(0)} used'),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      remaining >= 0
                          ? 'You have \$${remaining.toStringAsFixed(2)} left'
                          : 'You are over budget by \$${(-remaining).toStringAsFixed(2)}',
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'Category breakdown',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 240,
              child: PieChart(
                PieChartData(
                  sections: categoryTotals.entries.toList().asMap().entries.map((entry) {
                    final index = entry.key;
                    final item = entry.value;
                    final colors = [
                      Colors.blue,
                      Colors.orange,
                      Colors.green,
                      Colors.purple,
                      Colors.red,
                      Colors.teal,
                      Colors.cyan,
                    ];
                    return PieChartSectionData(
                      value: item.value,
                      title: '${item.key}\n\$${item.value.toStringAsFixed(0)}',
                      color: colors[index % colors.length],
                      radius: 60,
                    );
                  }).toList(),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHistoryTab(List<Expense> recent) {
    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            'Recent purchases',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 12),
          ...recent.map((expense) => Card(
                child: ListTile(
                  leading: CircleAvatar(
                    child: Text(expense.category.substring(0, 1)),
                  ),
                  title: Text(expense.title),
                  subtitle: Text('${expense.category} • ${DateFormat('MMM d, yyyy').format(expense.date)}'),
                  trailing: Text('\$${expense.amount.toStringAsFixed(2)}'),
                ),
              )),
        ],
      ),
    );
  }

  Widget _statTile(String label, String value) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: Theme.of(context).textTheme.labelMedium),
        const SizedBox(height: 4),
        Text(value, style: Theme.of(context).textTheme.titleLarge),
      ],
    );
  }
}

class ReceiptParseResult {
  ReceiptParseResult({
    required this.title,
    required this.amount,
    required this.category,
    required this.note,
  });

  final String title;
  final double amount;
  final String category;
  final String note;
}

class Expense {
  Expense({
    required this.id,
    required this.title,
    required this.amount,
    required this.category,
    required this.date,
    required this.note,
    required this.source,
  });

  final String id;
  final String title;
  final double amount;
  final String category;
  final DateTime date;
  final String note;
  final String source;

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'amount': amount,
        'category': category,
        'date': date.toIso8601String(),
        'note': note,
        'source': source,
      };

  factory Expense.fromJson(Map<String, dynamic> json) {
    return Expense(
      id: json['id'] as String,
      title: json['title'] as String,
      amount: (json['amount'] as num).toDouble(),
      category: json['category'] as String,
      date: DateTime.parse(json['date'] as String),
      note: json['note'] as String,
      source: json['source'] as String,
    );
  }
}
