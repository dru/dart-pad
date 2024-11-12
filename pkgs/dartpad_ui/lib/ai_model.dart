// Copyright (c) 2023, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

// ignore_for_file: prefer_const_constructors

import 'dart:async';

import 'package:collection/collection.dart';
import 'package:dartpad_shared/services.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'package:openai_dart/openai_dart.dart';

import 'flutter_samples.dart';
import 'gists.dart';
import 'model.dart';
import 'samples.g.dart';
import 'utils.dart';

// TODO: make sure that calls have built-in timeouts (10s, 60s, ...)

class AiAppModel extends AppModel {
  bool? _appIsFlutter;
  bool? _usesPackageWeb;

  final ValueNotifier<bool> appReady = ValueNotifier(false);

  final ValueNotifier<List<AnalysisIssue>> analysisIssues = ValueNotifier([]);

  final ValueNotifier<String> title = ValueNotifier('');

  final TextEditingController sourceCodeController = TextEditingController();
  final ValueNotifier<String> consoleOutput = ValueNotifier('');

  final ValueNotifier<bool> formattingBusy = ValueNotifier(false);
  final ValueNotifier<bool> compilingBusy = ValueNotifier(false);
  final ValueNotifier<bool> docHelpBusy = ValueNotifier(false);

  final StatusController editorStatus = StatusController();

  final ValueNotifier<VersionResponse?> runtimeVersions = ValueNotifier(null);

  final ValueNotifier<LayoutMode> _layoutMode = ValueNotifier(LayoutMode.both);

  AiAppModel() {
    consoleOutput.addListener(_recalcLayout);
  }

  void appendLineToConsole(String str) {
    consoleOutput.value += '$str\n';
  }

  void clearConsole() => consoleOutput.value = '';

  void dispose() {
    consoleOutput.removeListener(_recalcLayout);
  }

  void _recalcLayout() {
    final hasConsoleText = consoleOutput.value.isNotEmpty;
    final isFlutter = _appIsFlutter;
    final usesPackageWeb = _usesPackageWeb;

    if (isFlutter == null || usesPackageWeb == null) {
      _layoutMode.value = LayoutMode.both;
    } else if (usesPackageWeb) {
      _layoutMode.value = LayoutMode.both;
    } else if (!isFlutter) {
      _layoutMode.value = LayoutMode.justConsole;
    } else {
      _layoutMode.value = hasConsoleText ? LayoutMode.both : LayoutMode.justDom;
    }
  }
}

class AiAppServices extends AppServices {
  final AiAppModel aiAppModel;

  @override
  final AppModel appModel;

  final ValueNotifier<Channel> _channel = ValueNotifier(Channel.defaultChannel);

  final http.Client _httpClient = http.Client();
  late ServicesClient services;

  // ExecutionService? _executionService;
  // EditorService? _editorService;

  StreamSubscription<String>? stdoutSub;

  // TODO: Consider using DebounceStreamTransformer from package:rxdart.
  Timer? reanalysisDebouncer;

  AiAppServices(this.aiAppModel, this.appModel)
      : super(aiAppModel, Channel.defaultChannel, 'markdown') {
    // services = ServicesClient(_httpClient, rootUrl: channel.url);
  }

  // EditorService? get editorService => _editorService;
  // ExecutionService? get executionService => _executionService;

  void resetTo({String? type}) {
    type ??= 'dart';
    final source = Samples.getDefault(type: type);

    // Reset the source.
    aiAppModel.sourceCodeController.text = source;

    // Reset the title.
    aiAppModel.title.value = '';

    // Reset the console.
    aiAppModel.clearConsole();

    // // Reset the execution area.
    // executionService?.reset();

    aiAppModel.editorStatus.showToast('Created new ${titleCase(type)} snippet');
  }

  void _handleCodeChanged() {
    reanalysisDebouncer?.cancel();
    reanalysisDebouncer = Timer(const Duration(milliseconds: 1000), () {
      _reAnalyze();
      reanalysisDebouncer = null;
    });
  }

  Future<VersionResponse> populateVersions() async {
    final version = await services.version();
    aiAppModel.runtimeVersions.value = version;
    return version;
  }

  Future<void> performInitialLoad({
    String? gistId,
    String? sampleId,
    String? flutterSampleId,
    String? channel,
    required String fallbackSnippet,
  }) async {
    // Delay a bit for codemirror to initialize.
    await Future<void>.delayed(const Duration(milliseconds: 1));

    final loader = FlutterSampleLoader();
    final progress =
        aiAppModel.editorStatus.showMessage(initialText: 'Loading…');
    try {
      progress.close();

      aiAppModel.title.value = 'PRD';
      aiAppModel.sourceCodeController.text =
          '''# Frontend Requirements - Connections Game

A single-player word association game where players group 16 words into 4 sets of 4 related words each. Features admin capabilities for managing word sets and categories.

## Pages

### Game Page
- 4x4 grid of word tiles
- Words displayed randomly in grid
- Clickable/selectable word tiles
- Selected words highlighted
- Submit button (enabled only when 4 words selected)
- Display for:
  - Remaining attempts counter
  - Current score
  - Game over message when applicable
  - Success/error messages for submissions

### Admin Dashboard
- List of all word sets grouped by category
- Each set displays:
  - Category name
  - The 4 words in the set
  - Delete button
- Form to create new word set with:
  - Category name input
  - 4 word inputs
  - Submit button
- Success/error messages for operations

### Home Page
- Game description
- Start game button
- Admin Dashboard button (Navigation to admin dashboard)
''';

      aiAppModel.appReady.value = true;
    } catch (e) {
      aiAppModel.editorStatus.showToast('Error loading sample');
      progress.close();

      aiAppModel.appendLineToConsole('Error loading sample: $e');

      aiAppModel.sourceCodeController.text = fallbackSnippet;
      aiAppModel.appReady.value = true;
    } finally {
      loader.dispose();
    }

    return;
  }

  @override
  Future<void> performCompileAndRun() async {
    final source = aiAppModel.sourceCodeController.text;

    final progress =
        aiAppModel.editorStatus.showMessage(initialText: 'Generating…');

    try {
      // infer with OpenAI ChatGPT-4o streaming using openAi pub
      appModel.sourceCodeController.text = '';
      const openaiApiKey = 'KEY_HERE'; // Replace with your OpenAI API key

      final client = OpenAIClient(apiKey: openaiApiKey);

      final stream = client.createChatCompletionStream(
        request: CreateChatCompletionRequest(
          model: ChatCompletionModel.modelId('gpt-4o'),
          temperature: 0.35,
          maxCompletionTokens: 15000,
          messages: [
            ChatCompletionMessage.system(
              content:
                  'You are a Flutter/Dart developer and use most recent Flutter version 3.24\n'
                  'You develop complete functional apps that run standalone in browser with following requirements:\n'
                  '1. Disable debug banner with `debugShowCheckedModeBanner: false`\n'
                  '2. Use Color(0xFF0205BF) as theme primary color\n Use folowing theme data: \n'
                  '''ThemeData(
                        useMaterial3: true,
                        colorScheme: ColorScheme.fromSeed(
                          seedColor: Color(0xFF0205BF),
                          dynamicSchemeVariant: DynamicSchemeVariant.fidelity, // Important
                          brightness: Brightness.light,
                        ),
                    )
                  '''
                  '3. You reply with correct code organized in one file for Flutter that represents complete app. No explanations for code.\n'
                  'No need for ```dart``` or ```flutter``` code blocks. Just code starting with \'import\' no other ouside code explanations.\n'
                  '4. Store all necassary data in variables, no need for data fetching or API calls.\n'
                  '5. App should be complete and standalone. No unfinished parts.\n'
                  '6. All components described in requirements should be present in code and functional.\n'
                  '7. Do your best to provide correct code for requirements.\n'
                  '8. Implement all requirements in one file.\n'
                  '9. You can use any Flutter/Dart features and widgets.\n'
                  '10. Do not write mock code. You can use sample data.\n'
                  '11. App should be self contained and complete\n'
                  '12. If a UI element is described, implement its underlying functionality. Do your best to infer the intended functionality.\n'
                  '13. Award points for correct code and functionality. Award partial points for partially correct code and functionality.\n'
                  '14. All data flow should be implemented as intended by requirements.\n'
                  '15. App should win app store award for best app.\n',
            ),
            ChatCompletionMessage.user(
              content: ChatCompletionUserMessageContent.string(
                'Write Flutter code for following requirements, implement every feature described. User could miss some details, implement intended functionality as well.\n\n$source',
              ),
            ),
          ],
        ),
      );
      await for (final res in stream) {
        appModel.sourceCodeController.text += res.choices.first.delta.content
                ?.replaceAll('```dart', '')
                .replaceAll('```', '')
                .replaceAll('dart\n', '') ??
            '';
      }
    } catch (error) {
      aiAppModel.clearConsole();

      aiAppModel.editorStatus.showToast('Compilation failed');

      if (error is ApiRequestError) {
        aiAppModel.appendLineToConsole(error.message);
        aiAppModel.appendLineToConsole(error.body);
      } else {
        aiAppModel.appendLineToConsole('$error');
      }
    } finally {
      progress.close();
    }
  }

  Future<FormatResponse> format(SourceRequest request) async {
    try {
      aiAppModel.formattingBusy.value = true;
      return await services.format(request);
    } finally {
      aiAppModel.formattingBusy.value = false;
    }
  }

  Future<DocumentResponse> document(SourceRequest request) async {
    return await services.document(request);
  }

  Future<GeminiResponse> gemini(SourceRequest request) async {
    return await services.gemini(request);
  }

  Future<CompileResponse> compile(CompileRequest request) async {
    try {
      aiAppModel.compilingBusy.value = true;
      return await services.compile(request);
    } finally {
      aiAppModel.compilingBusy.value = false;
    }
  }

  Future<CompileDDCResponse> _compileDDC(CompileRequest request) async {
    try {
      aiAppModel.compilingBusy.value = true;
      return await services.compileDDC(request);
    } finally {
      aiAppModel.compilingBusy.value = false;
    }
  }

  // void registerExecutionService(ExecutionService? executionService) {
  //   // unregister the old
  //   stdoutSub?.cancel();

  //   // replace the service
  //   _executionService = executionService;

  //   // register the new
  //   if (_executionService != null) {
  //     stdoutSub =
  //         _executionService!.onStdout.listen(aiAppModel.appendLineToConsole);
  //   }
  // }

  // void registerEditorService(EditorService? editorService) {
  //   _editorService = editorService;
  // }

  // void _executeJavaScript(
  //   String javaScript, {
  //   required String dartSource,
  //   String? modulesBaseUrl,
  //   String? engineVersion,
  // }) {
  //   aiAppModel._appIsFlutter = hasFlutterWebMarker(javaScript);
  //   aiAppModel._usesPackageWeb = hasPackageWebImport(dartSource);
  //   aiAppModel._recalcLayout();

  //   _executionService?.execute(
  //     javaScript,
  //     modulesBaseUrl: modulesBaseUrl,
  //     engineVersion: engineVersion,
  //   );
  // }

  void dispose() {
    _httpClient.close();

    aiAppModel.sourceCodeController.removeListener(_handleCodeChanged);
  }

  Future<void> _reAnalyze() async {
    try {
      final results = await services.analyze(
        SourceRequest(source: aiAppModel.sourceCodeController.text),
      );
      aiAppModel.analysisIssues.value = results.issues;
    } catch (error) {
      aiAppModel.analysisIssues.value = [
        AnalysisIssue(
          kind: 'error',
          message: '$error',
          location: Location(line: 0, column: 0),
        ),
      ];
    }
  }

  void _updateEditorProblemsStatus() {
    final issues = aiAppModel.analysisIssues.value;
    final progress = aiAppModel.editorStatus.getNamedMessage('problems');

    if (issues.isEmpty) {
      progress?.close();
    } else {
      final message = '${issues.length} ${pluralize('issue', issues.length)}';
      if (progress == null) {
        aiAppModel.editorStatus
            .showMessage(initialText: message, name: 'problems');
      } else {
        progress.updateText(message);
      }
    }
  }
}
