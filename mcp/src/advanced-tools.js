export function registerAdvancedEngineeringTools(server, deps) {
  const { z, PROJECT_ID, gitlabRequest, gitlabText, resultText, setRecord } = deps;
  const base = '/projects/' + encodeURIComponent(PROJECT_ID);
  const search = async (term, limit = 50) => gitlabRequest(
    'TOKEN', base + '/search?scope=blobs&search=' + encodeURIComponent(term) + '&per_page=' + limit
  );
  const searchWithToken = async (token, term, limit = 50) => gitlabRequest(
    token, base + '/search?scope=blobs&search=' + encodeURIComponent(term) + '&per_page=' + limit
  );
  const read = async (token, path) => {
    const file = await gitlabRequest(token, base + '/repository/files/' + encodeURIComponent(path) + '?ref=main');
    if (file.encoding !== 'base64') throw new Error('Unsupported encoding for ' + path);
    return Buffer.from(file.content, 'base64').toString('utf8');
  };
  const tree = async (token, path = '') => {
    const out = [];
    for (let page = 1; page <= 10; page += 1) {
      let url = base + '/repository/tree?ref=main&recursive=true&per_page=100&page=' + page;
      if (path) url += '&path=' + encodeURIComponent(path);
      const batch = await gitlabRequest(token, url);
      out.push(...batch);
      if (batch.length < 100) break;
    }
    return out;
  };
  const pipelineDetails = async (token, pipelineId) => {
    const pipeline = pipelineId
      ? await gitlabRequest(token, base + '/pipelines/' + pipelineId)
      : (await gitlabRequest(token, base + '/pipelines?ref=main&per_page=1&order_by=id&sort=desc'))[0];
    if (!pipeline) return null;
    const jobs = await gitlabRequest(token, base + '/pipelines/' + pipeline.id + '/jobs?per_page=100');
    const detailed = await Promise.all(jobs.map(async job => {
      let trace = '';
      if (['failed', 'success', 'canceled'].includes(job.status)) {
        try { trace = await gitlabText(token, base + '/jobs/' + job.id + '/trace'); }
        catch (error) { trace = '[TRACE UNAVAILABLE] ' + error.message; }
      }
      const lines = trace.split(/\r?\n/);
      const hits = lines.map((line, index) => ({ line: index + 1, text: line }))
        .filter(item => /(^|[^A-Z])(error:|fatal error:|undefined reference|duplicate symbol|no such file|not found|failed|exception|error C\d+)([^A-Z]|$)/i.test(item.text))
        .slice(0, 80);
      return { id: job.id, name: job.name, stage: job.stage, status: job.status,
        failure_reason: job.failure_reason || null, duration: job.duration || null,
        trace_available: Boolean(trace) && !trace.startsWith('[TRACE UNAVAILABLE]'),
        diagnostic_lines: hits, trace_excerpt: trace ? lines.slice(Math.max(0, (hits[0]?.line || 1) - 8), Math.min(lines.length, (hits[0]?.line || 1) + 25)).join('\n').slice(0, 12000) : '' };
    }));
    return { pipeline: { id: pipeline.id, status: pipeline.status, sha: pipeline.sha, ref: pipeline.ref, web_url: pipeline.web_url, created_at: pipeline.created_at }, jobs: detailed };
  };

  server.registerTool('diagnose_root_cause', {
    title: 'Deep root cause investigation',
    description: 'Investigate a reported Taurus bug across source search and related execution paths. Returns evidence, competing hypotheses, and missing proof; it does not pretend source inspection is a build or runtime test.',
    inputSchema: { symptom: z.string().min(5).max(4000), feature: z.string().max(160).optional(), log_excerpt: z.string().max(12000).optional() },
    annotations: { readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: true }
  }, async ({ symptom, feature, log_excerpt }) => {
    const terms = [...new Set([...(feature ? [feature] : []), ...symptom.match(/[A-Za-z_][A-Za-z0-9_]{3,}/g) || []])].slice(0, 8);
    const batches = await Promise.all(terms.map(async term => ({ term, matches: await searchWithToken(deps.gitlabToken, term, 30) })));
    const evidence = [];
    for (const batch of batches) for (const hit of batch.matches) evidence.push({ term: batch.term, path: hit.path, line: hit.startline, excerpt: String(hit.data || '').slice(0, 2500) });
    const pipeline = await pipelineDetails(deps.gitlabToken).catch(error => ({ unavailable: error.message }));
    return resultText({ status: 'investigation_complete_source_evidence_only', symptom, feature: feature || null, log_excerpt: log_excerpt || null,
      searched_terms: terms, evidence: evidence.slice(0, 100), latest_pipeline: pipeline,
      required_next_steps: ['Read complete matching files', 'Trace callers and callees', 'Compare the suspected change with its parent', 'Confirm the earliest failure from an actual log or reproduction'],
      confidence: 'UNVERIFIED until the evidence is correlated with full source and a reproducible failure',
      warning: 'Search matches and pipeline excerpts are evidence leads, not a proven root cause.' });
  });

  server.registerTool('investigate_build_failure', {
    title: 'Automatic build failure investigator',
    description: 'Retrieves a selected or latest main pipeline, job states, raw trace excerpts, compiler errors, and CI failure reasons. Distinguishes quota/runner failures from actual compiler failures.',
    inputSchema: { pipeline_id: z.number().int().positive().optional() },
    annotations: { readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: true }
  }, async ({ pipeline_id }) => {
    const report = await pipelineDetails(deps.gitlabToken, pipeline_id);
    if (!report) return resultText({ status: 'no_pipeline_found' });
    const failed = report.jobs.filter(job => job.status === 'failed');
    const compiler = failed.filter(job => job.diagnostic_lines.some(line => /error:|fatal error:|undefined reference|duplicate symbol/i.test(line.text)));
    const infra = failed.filter(job => job.failure_reason || !job.trace_available);
    return resultText({ ...report, failed_job_count: failed.length, compiler_failure_candidates: compiler.map(job => ({ id: job.id, name: job.name, diagnostic_lines: job.diagnostic_lines })),
      infrastructure_or_unclassified_failures: infra.map(job => ({ id: job.id, name: job.name, failure_reason: job.failure_reason, trace_available: job.trace_available })),
      interpretation: compiler.length ? 'Compiler/test diagnostics were found in actual failed job traces.' : failed.length ? 'Jobs failed, but no compiler failure was established by the retrieved trace. Inspect failure_reason and trace availability.' : 'No failed jobs reported.' });
  });

  server.registerTool('detect_regressions', {
    title: 'Detect code regressions between revisions',
    description: 'Compares two Git refs using GitLab compare and highlights changed paths and commit history. It identifies suspects, not causation.',
    inputSchema: { from: z.string().min(1).max(120), to: z.string().min(1).max(120), path: z.string().max(240).optional() },
    annotations: { readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: true }
  }, async ({ from, to, path }) => {
    const comparison = await gitlabRequest(deps.gitlabToken, base + '/repository/compare?from=' + encodeURIComponent(from) + '&to=' + encodeURIComponent(to) + '&straight=true');
    let diffs = comparison.diffs || [];
    if (path) diffs = diffs.filter(diff => diff.new_path === path || diff.old_path === path);
    return resultText({ from, to, compare_timeout: comparison.compare_timeout || false, commits: (comparison.commits || []).map(c => ({ id: c.id, title: c.title, committed_date: c.committed_date })),
      changed_files: diffs.map(d => ({ old_path: d.old_path, new_path: d.new_path, new_file: d.new_file, deleted_file: d.deleted_file, renamed_file: d.renamed_file, diff: String(d.diff || '').slice(0, 12000) })),
      status: 'SUSPECTS_ONLY', instruction: 'Read full before/after files and inspect parent and subsequent commits before attributing a regression.' });
  });

  server.registerTool('map_dependencies', {
    title: 'Map cross-file symbol dependencies',
    description: 'Finds declarations and references for a symbol across the repository and groups likely callers, implementations, hooks, and configuration locations.',
    inputSchema: { symbol: z.string().min(2).max(180) },
    annotations: { readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: true }
  }, async ({ symbol }) => {
    const hits = await searchWithToken(deps.gitlabToken, symbol, 100);
    return resultText({ symbol, match_count: hits.length, locations: hits.map(h => ({ path: h.path, line: h.startline, excerpt: String(h.data || '').slice(0, 5000),
      likely_role: /%hook|%group|MSHook|hook/i.test(h.data || '') ? 'runtime_hook_candidate' : /#import|@import|import /i.test(h.data || '') ? 'dependency_or_import' : /interface|implementation|class|struct|function|def /i.test(h.data || '') ? 'declaration_or_implementation_candidate' : 'reference_candidate' })),
      caveat: 'GitLab blob search is not a compiler call graph; inspect complete files and conditional compilation.' });
  });

  server.registerTool('generate_targeted_tests', {
    title: 'Generate targeted regression test plan',
    description: 'Creates a test plan and starter test cases from a feature description and expected behavior. It does not claim tests were added or executed.',
    inputSchema: { feature: z.string().min(2).max(160), expected_behavior: z.string().min(5).max(3000), failure_case: z.string().max(2000).optional() },
    annotations: { readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: true }
  }, async ({ feature, expected_behavior, failure_case }) => {
    const hits = await searchWithToken(deps.gitlabToken, feature, 40);
    const paths = [...new Set(hits.map(h => h.path))].slice(0, 30);
    return resultText({ feature, expected_behavior, failure_case: failure_case || null, related_files: paths,
      test_plan: [{ case: 'expected behavior', arrange: 'Create the minimum valid feature state', act: 'Invoke the relevant feature entry point', assert: expected_behavior },
        { case: 'missing or invalid state', arrange: 'Remove or invalidate required state', act: 'Invoke the same entry point', assert: 'No crash; safe and documented fallback' },
        { case: 'repeat invocation', arrange: 'Use the same state twice', act: 'Invoke twice', assert: 'No duplicate observers, hooks, writes, or UI elements' },
        ...(failure_case ? [{ case: 'reported regression', arrange: 'Recreate the reported failing state', act: 'Run the original failing sequence', assert: failure_case }] : [])],
      status: 'TEST_PLAN_ONLY', next_step: 'Read the related files and adapt these cases to the project actual harness before adding or running tests.' });
  });

  server.registerTool('analyze_crash_log', {
    title: 'Analyze iOS or Spotify crash log',
    description: 'Parses a supplied crash report or stack trace, extracts exception and symbol clues, and searches Taurus source for matching frames.',
    inputSchema: { crash_log: z.string().min(30).max(30000) },
    annotations: { readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: true }
  }, async ({ crash_log }) => {
    const exception = crash_log.match(/Exception Type:\s*([^\r\n]+)/i)?.[1] || crash_log.match(/Termination Reason:\s*([^\r\n]+)/i)?.[1] || null;
    const crashed = crash_log.match(/Triggered by Thread:\s*(\d+)/i)?.[1] || null;
    const frames = [...crash_log.matchAll(/(?:\d+\s+)([A-Za-z_][A-Za-z0-9_.:$<>-]{2,})\s+\+\s+\d+/g)].map(m => m[1]).slice(0, 30);
    const candidates = [...new Set(frames.flatMap(frame => frame.split(/[.:$<>]/).filter(part => part.length >= 4)))].slice(0, 12);
    const matches = await Promise.all(candidates.map(async term => ({ term, matches: await searchWithToken(deps.gitlabToken, term, 10).catch(() => []) })));
    return resultText({ exception, triggered_thread: crashed, extracted_frames: frames, source_matches: matches,
      interpretation: 'Stack symbols can be stripped or framework-owned. A source match is not proof that Taurus caused the crash.',
      missing_evidence: ['Full unredacted symbolicated report where safe', 'Spotify and iOS versions', 'Reproduction steps', 'Whether the crash reproduces with the feature disabled'] });
  });

  server.registerTool('check_feature_integrity', {
    title: 'Check feature implementation integrity',
    description: 'Audits whether a named feature has discoverable UI, persistence, runtime integration, and test/build references. Reports evidence gaps rather than assuming a search match means it works.',
    inputSchema: { feature: z.string().min(2).max(160) },
    annotations: { readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: true }
  }, async ({ feature }) => {
    const terms = [...new Set([feature, ...feature.split(/[\s/_-]+/).filter(t => t.length >= 4)])].slice(0, 6);
    const batches = await Promise.all(terms.map(async term => ({ term, hits: await searchWithToken(deps.gitlabToken, term, 60) })));
    const all = batches.flatMap(b => b.hits.map(h => ({ term: b.term, path: h.path, line: h.startline, excerpt: String(h.data || '').slice(0, 2000) })));
    const classify = (regex) => all.filter(h => regex.test(h.path + '\n' + h.excerpt)).slice(0, 30);
    return resultText({ feature, evidence_count: all.length, ui_candidates: classify(/Settings|UI|View|Controller|Menu|Cell|Header/i),
      persistence_candidates: classify(/Store|Defaults|Preference|Key|Persist|Database/i),
      runtime_candidates: classify(/\.x$|Hook|MSHook|Logos|Playback|Spotify/i),
      test_candidates: classify(/test|harness|spec/i),
      audit_status: 'SOURCE_DISCOVERY_ONLY',
      gaps_to_verify: ['Read complete implementations', 'Trace UI action to persisted setting and runtime behavior', 'Check target membership and build configuration', 'Run tests/build and verify on device'] });
  });

  server.registerTool('validate_candidate_changes', {
    title: 'Validate candidate source changes',
    description: 'Performs source-level hygiene checks on proposed file contents supplied by the caller. This is not a compiler and never reports a build as failed or passed.',
    inputSchema: { files: z.array(z.object({ path: z.string().min(1).max(240), content: z.string().max(200000) })).min(1).max(20) },
    annotations: { readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: true }
  }, async ({ files }) => {
    const reports = files.map(file => {
      const lines = file.content.split(/\r?\n/);
      const checks = [];
      if (/^(<<<<<<<|=======|>>>>>>>)(?:\s|$)/m.test(file.content)) checks.push({ check: 'merge_conflict_markers', status: 'FAIL', evidence: 'Conflict marker detected' });
      else checks.push({ check: 'merge_conflict_markers', status: 'PASS' });
      if (/\s+$/.test(file.content)) checks.push({ check: 'trailing_whitespace', status: 'WARN', evidence: 'Trailing whitespace found' });
      else checks.push({ check: 'trailing_whitespace', status: 'PASS' });
      if (file.content.includes('\0')) checks.push({ check: 'binary_content', status: 'FAIL', evidence: 'NUL byte found in text candidate' });
      else checks.push({ check: 'binary_content', status: 'PASS' });
      if (/\bTODO\b|\bFIXME\b/.test(file.content)) checks.push({ check: 'unfinished_markers', status: 'WARN', evidence: 'TODO/FIXME marker remains' });
      const braceDelta = (file.content.match(/{/g) || []).length - (file.content.match(/}/g) || []).length;
      checks.push({ check: 'raw_brace_count', status: braceDelta === 0 ? 'PASS' : 'WARN', evidence: 'Net brace count ' + braceDelta + '; strings/comments/preprocessor branches are not parsed' });
      return { path: file.path, line_count: lines.length, checks };
    });
    return resultText({ status: 'SOURCE_HYGIENE_ONLY_NOT_BUILD_VERIFIED', files: reports,
      not_performed: ['Compiler or linker', 'Theos build', 'Unit/integration tests', 'Spotify runtime validation'],
      instruction: 'Treat warnings as review leads. Run the real project build and tests before claiming verification.' });
  });

  server.registerTool('scan_repository_health', {
    title: 'Scan repository health indicators',
    description: 'Scans tracked source for common maintenance and integration risk indicators such as TODO markers, conflict markers, deprecated API clues, and suspicious empty files.',
    inputSchema: { path: z.string().max(200).optional() },
    annotations: { readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: true }
  }, async ({ path }) => {
    const entries = await tree(deps.gitlabToken, path || '');
    const files = entries.filter(e => e.type === 'blob').slice(0, 250);
    const candidates = files.filter(f => /\.(?:m|mm|h|x|xm|swift|plist|json|yml|yaml|sh|py)$/i.test(f.path)).slice(0, 100);
    const reports = await Promise.all(candidates.map(async f => {
      try {
        const content = await read(deps.gitlabToken, f.path);
        const flags = [];
        if (/^(<<<<<<<|=======|>>>>>>>)(?:\s|$)/m.test(content)) flags.push('merge-conflict-marker');
        if (/\bTODO\b|\bFIXME\b/.test(content)) flags.push('unfinished-marker');
        if (/imageEdgeInsets|UIApplication.shared.keyWindow|keyWindow\b/.test(content)) flags.push('deprecated-or-fragile-api-review');
        if (!content.trim()) flags.push('empty-source-file');
        return flags.length ? { path: f.path, flags } : null;
      } catch { return { path: f.path, flags: ['read-failed'] }; }
    }));
    return resultText({ scanned_file_count: candidates.length, findings: reports.filter(Boolean),
      coverage: 'At most 100 source-like files per run; this is a heuristic scan, not a complete static analyzer.' });
  });

  server.registerTool('check_runtime_compatibility', {
    title: 'Check iOS and Spotify runtime compatibility',
    description: 'Searches the codebase for API availability and runtime integration clues against a caller-supplied target environment. Flags candidates for manual SDK and target-configuration verification.',
    inputSchema: { target_ios: z.string().min(2).max(30), spotify_version: z.string().max(40).optional(), architecture: z.string().max(40).optional(), feature_or_symbol: z.string().max(160).optional() },
    annotations: { readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: true }
  }, async ({ target_ios, spotify_version, architecture, feature_or_symbol }) => {
    const terms = [...new Set([...(feature_or_symbol ? [feature_or_symbol] : []), 'available', 'API_AVAILABLE', 'NS_AVAILABLE', 'imageEdgeInsets', 'keyWindow'])].slice(0, 8);
    const batches = await Promise.all(terms.map(async term => ({ term, hits: await searchWithToken(deps.gitlabToken, term, 30).catch(() => []) })));
    return resultText({ target: { ios: target_ios, spotify_version: spotify_version || null, architecture: architecture || null },
      evidence: batches.map(b => ({ term: b.term, matches: b.hits.map(h => ({ path: h.path, line: h.startline, excerpt: String(h.data || '').slice(0, 1800) })) })),
      status: 'COMPATIBILITY_CANDIDATES_ONLY',
      required_checks: ['Inspect SDK availability annotations and weak-linking behavior', 'Inspect Theos deployment target and architecture settings', 'Verify Spotify selectors/classes against the supplied app version', 'Compile against the actual SDK and test on target device'] });
  });

  server.registerTool('draft_feature_documentation', {
    title: 'Draft feature documentation from source',
    description: 'Builds a documentation draft from repository search evidence and paths. It does not edit or commit documentation.',
    inputSchema: { feature: z.string().min(2).max(160), audience: z.enum(['developer', 'user']).optional() },
    annotations: { readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: true }
  }, async ({ feature, audience = 'developer' }) => {
    const hits = await searchWithToken(deps.gitlabToken, feature, 50);
    const locations = hits.slice(0, 30).map(h => ({ path: h.path, line: h.startline, excerpt: String(h.data || '').slice(0, 1500) }));
    return resultText({ feature, audience, source_locations: locations, documentation_draft: {
      heading: feature, sections: audience === 'user'
        ? ['What the feature does', 'How to enable it', 'Settings and behavior', 'Known limitations']
        : ['Architecture overview', 'Entry points and runtime hooks', 'State and persistence', 'Dependencies and lifecycle', 'Build integration', 'Tests and verification'],
      evidence_rule: 'Populate each section only after reading the complete source files. Mark undocumented behavior as unknown.' },
      status: 'DOCUMENTATION_OUTLINE_ONLY' });
  });

  server.registerTool('predict_change_impact', {
    title: 'Predict cross-file change impact',
    description: 'Examines proposed file paths and searches for related symbols, imports, selectors, and feature references to identify likely downstream impact before editing.',
    inputSchema: { paths: z.array(z.string().min(1).max(240)).min(1).max(10) },
    annotations: { readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: true }
  }, async ({ paths }) => {
    const reports = await Promise.all(paths.map(async path => {
      const name = path.split('/').pop().replace(/\.[^.]+$/, '');
      const terms = [...new Set([name, ...name.split(/(?=[A-Z])|[_-]/).filter(t => t.length >= 4)])].slice(0, 5);
      const results = await Promise.all(terms.map(async term => ({ term, hits: await searchWithToken(deps.gitlabToken, term, 40).catch(() => []) })));
      return { path, terms, related_locations: results.flatMap(r => r.hits.map(h => ({ term: r.term, path: h.path, line: h.startline, excerpt: String(h.data || '').slice(0, 1500) }))).filter(h => h.path !== path).slice(0, 80) };
    }));
    return resultText({ files: reports, status: 'IMPACT_ESTIMATE_NOT_GUARANTEE',
      next_steps: ['Read every impacted implementation', 'Trace runtime call sites and shared state', 'Check target/build inclusion', 'Add regression coverage for neighboring behavior'] });
  });

  server.registerTool('refresh_project_intelligence', {
    title: 'Build and persist Taurus project intelligence index',
    description: 'Indexes the main branch file tree and high-level feature areas into PostgreSQL so future investigations can start from a repository map. Refreshes the saved index when requested.',
    inputSchema: { force_refresh: z.boolean().optional() },
    annotations: { readOnlyHint: false, destructiveHint: false, idempotentHint: false, openWorldHint: true }
  }, async ({ force_refresh = false }) => {
    const entries = await tree(deps.gitlabToken);
    const files = entries.filter(e => e.type === 'blob').map(e => e.path);
    const areas = {};
    for (const file of files) {
      const top = file.split('/').slice(0, 3).join('/');
      areas[top] = (areas[top] || 0) + 1;
    }
    const index = { branch: 'main', indexed_at: new Date().toISOString(), file_count: files.length, files: files.slice(0, 5000), areas };
    await setRecord('project_intelligence', 'main', index);
    return resultText({ status: 'indexed', branch: 'main', file_count: files.length, saved_to: 'PostgreSQL project_intelligence/main',
      largest_areas: Object.entries(areas).sort((a,b) => b[1]-a[1]).slice(0, 30).map(([path,count]) => ({ path, file_count: count })),
      note: force_refresh ? 'Index refreshed on explicit request.' : 'Index rebuilt from the current main tree.' });
  });
}
