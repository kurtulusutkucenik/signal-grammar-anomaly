function out = run_analysis(varargin)
% RUN_ANALYSIS  Deterministic Monte Carlo ECCM and spoof/replay benchmark.
%
%   OUT = RUN_ANALYSIS() runs the Phase-5 Monte Carlo study with
%   CONFIGURE_HEADLESS_GRAPHICS, prints two Markdown tables, saves
%   docs/images/monte-carlo-eccm.png and writes CSV/MAT summaries under
%   results/.
%
%   OUT = RUN_ANALYSIS(RESULTS_DIR, IMAGE_PATH) overrides the output paths.
%
%   Experiment A: mean PDR versus JSR ([-5 0 5 10 15 20] dB) for
%   spot_jamming and sweep_jamming, comparing the conservative fixed-channel
%   baseline, blind FHSS and adaptive blacklisted FHSS.
%
%   Experiment B: nominal FPR, telemetry-spoofing TPR, replay TPR and
%   attack-start localization MAE at three sensor/GNSS-noise and injection
%   levels. A nominal false alarm is either a grammar attack alarm or an ECCM
%   jammer alarm. TPR requires the correct attack class. MAE is the mean
%   absolute error between the detected first anomaly time and the true
%   attack start, over true positives only (`n/a` when there are none).
%
%   The study uses fixed seeds. With the default 20 s scenarios it completes
%   in roughly 30-60 s on the project's headless CI target.
%
%   See also DEFAULT_CFG, SYNTH_TELEMETRY, ECCM_FHSS, GRAMMAR_DETECTOR,
%   CONFIGURE_HEADLESS_GRAPHICS.

  root = fileparts(fileparts(mfilename('fullpath')));
  addpath(fullfile(root, 'config'), '-begin');
  addpath(fullfile(root, 'lib'), '-begin');

  if nargin >= 1 && ~isempty(varargin{1})
    results_dir = char(varargin{1});
  else
    results_dir = fullfile(root, 'results');
  end
  if nargin >= 2 && ~isempty(varargin{2})
    image_path = char(varargin{2});
  else
    image_path = fullfile(root, 'docs', 'images', 'monte-carlo-eccm.png');
  end
  ensure_dir(results_dir);
  ensure_parent(image_path);

  configure_headless_graphics();
  started = tic;
  fprintf('analysis: Monte Carlo ECCM + spoof/replay benchmark\n');

  % --- Experiment A: ECCM PDR versus JSR --------------------------------
  base_seed = 9100;
  n_a = 4;
  jsr_levels = [-5, 0, 5, 10, 15, 20];
  jammer_names = {'spot_jamming', 'sweep_jamming'};
  pdr_acc = zeros(numel(jsr_levels), numel(jammer_names), 3);
  cfg_a = default_cfg();

  for i = 1:numel(jsr_levels)
    % The production validator requires positive attack JSR; the Monte
    % Carlo grid deliberately includes negative JSR, so the physical model
    % is evaluated with the requested grid value after validation.
    cfg_a.attack.spot_jsr_db = jsr_levels(i);
    cfg_a.attack.sweep_jsr_db = jsr_levels(i);
    for j = 1:numel(jammer_names)
      for trial = 1:n_a
        seed = base_seed + 1000*i + 100*j + trial;
        tm = synth_telemetry(cfg_a, jammer_names{j}, seed);
        eccm = eccm_fhss(tm, cfg_a);
        pdr_acc(i, j, :) = pdr_acc(i, j, :) + ...
            reshape([eccm.pdr_fixed, eccm.pdr_fhss, eccm.pdr_adaptive], ...
                    1, 1, 3);
      end
    end
  end
  pdr = pdr_acc / n_a;

  % --- Experiment B: spoof/replay detection under stress ----------------
  n_b = 3;
  level_names = {'low', 'medium', 'high'};
  noise_scale = [0.5, 1.0, 2.0];
  spoof_scale = [0.20, 0.60, 1.00];
  replay_scale = [0.20, 0.60, 1.60];
  b_scenarios = {'nominal', 'telemetry_spoofing', 'replay_attack'};
  hits = zeros(numel(level_names), numel(b_scenarios));
  mae = nan(numel(level_names), 2);

  for level = 1:numel(level_names)
    cfg_b = apply_stress(default_cfg(), noise_scale(level), ...
                         spoof_scale(level), replay_scale(level));
    for s = 1:numel(b_scenarios)
      errors = nan(n_b, 1);
      for trial = 1:n_b
        seed = base_seed + 2000 + 100*level + 10*s + trial;
        [tm, truth] = synth_telemetry(cfg_b, b_scenarios{s}, seed);
        eccm = eccm_fhss(tm, cfg_b);
        grammar = grammar_detector(tm, cfg_b, eccm);

        switch s
          case 1
            if grammar.attack_detected || eccm.jammer_detected
              hits(level, s) = hits(level, s) + 1;
            end
          case 2
            if grammar.attack_detected && ...
               strcmp(grammar.attack_type, 'telemetry_spoofing')
              hits(level, s) = hits(level, s) + 1;
              if isfinite(grammar.attack_start_s)
                errors(trial) = abs(grammar.attack_start_s - ...
                                    truth.attack_start_s);
              end
            end
          case 3
            if grammar.attack_detected && ...
               strcmp(grammar.attack_type, 'replay_attack')
              hits(level, s) = hits(level, s) + 1;
              if isfinite(grammar.attack_start_s)
                errors(trial) = abs(grammar.attack_start_s - ...
                                    truth.attack_start_s);
              end
            end
        end
      end
      valid = errors(isfinite(errors));
      if s > 1 && ~isempty(valid)
        mae(level, s-1) = mean(valid);
      end
    end
  end

  detection = struct();
  detection.level_names = level_names;
  detection.noise_scale = noise_scale;
  detection.spoof_scale = spoof_scale;
  detection.replay_scale = replay_scale;
  detection.trials_per_level = n_b;
  detection.fpr = hits(:, 1) / n_b;
  detection.tpr_spoof = hits(:, 2) / n_b;
  detection.tpr_replay = hits(:, 3) / n_b;
  detection.mae_spoof = mae(:, 1)';
  detection.mae_replay = mae(:, 2)';

  out = struct();
  out.root = root;
  out.results_dir = results_dir;
  out.image_path = image_path;
  out.jsr_db = jsr_levels;
  out.jammer_types = jammer_names;
  out.seeds_per_pdr_cell = n_a;
  out.pdr = pdr;
  out.detection = detection;

  print_tables(out);
  save_summaries(out);
  render_monte_carlo_plot(out);
  out.elapsed_s = toc(started);
  fprintf('analysis: image -> %s\n', image_path);
  fprintf('analysis: completed in %.1f s\n', out.elapsed_s);
end

% -------------------------------------------------------------------------
function print_tables(out)
% Emit the exact Markdown blocks copied into README.md.
  n_a = out.seeds_per_pdr_cell;
  fprintf('\n### Experiment A - ECCM anti-jamming PDR (mean of %d seeds per cell)\n\n', n_a);
  fprintf('| Scenario | JSR [dB] | Fixed PDR | FHSS PDR | Adaptive PDR |\n');
  fprintf('|---|---:|---:|---:|---:|\n');
  for i = 1:numel(out.jsr_db)
    for j = 1:numel(out.jammer_types)
      fprintf('| %s | %d | %.3f | %.3f | %.3f |\n', ...
              out.jammer_types{j}, out.jsr_db(i), out.pdr(i,j,1), ...
              out.pdr(i,j,2), out.pdr(i,j,3));
    end
  end

  fprintf('\n### Experiment B - Spoofing/replay detection (%d seeds per level)\n\n', ...
          out.detection.trials_per_level);
  fprintf(['| Level | Sensor/GNSS noise | Spoof injection | Replay injection | ' ...
           'Nominal FPR | Spoof TPR | Replay TPR | Spoof MAE [s] | ' ...
           'Replay MAE [s] |\n']);
  fprintf('|---|---:|---:|---:|---:|---:|---:|---:|---:|\n');
  for level = 1:numel(out.detection.level_names)
    fprintf('| %s | %.2fx | %.2fx | %.2fx | %.3f | %.3f | %.3f | %s | %s |\n', ...
            out.detection.level_names{level}, ...
            out.detection.noise_scale(level), ...
            out.detection.spoof_scale(level), ...
            out.detection.replay_scale(level), ...
            out.detection.fpr(level), ...
            out.detection.tpr_spoof(level), ...
            out.detection.tpr_replay(level), ...
            format_mae(out.detection.mae_spoof(level)), ...
            format_mae(out.detection.mae_replay(level)));
  end
  fprintf('\n');
end

% -------------------------------------------------------------------------
function text = format_mae(value)
  if isfinite(value)
    text = sprintf('%.3f', value);
  else
    text = 'n/a';
  end
end

% -------------------------------------------------------------------------
function save_summaries(out)
% Keep the raw Monte Carlo data machine-readable for later inspection.
  pdr_path = fullfile(out.results_dir, 'monte_carlo_pdr.csv');
  fid = fopen(pdr_path, 'w');
  if fid < 0
    error('run_analysis:ioError', 'Could not write %s', pdr_path);
  end
  cleanup = onCleanup(@() fclose(fid)); %#ok<NASGU>
  fprintf(fid, 'scenario,jsr_db,pdr_fixed,pdr_fhss,pdr_adaptive\n');
  for i = 1:numel(out.jsr_db)
    for j = 1:numel(out.jammer_types)
      fprintf(fid, '%s,%d,%.6f,%.6f,%.6f\n', out.jammer_types{j}, ...
              out.jsr_db(i), out.pdr(i,j,1), out.pdr(i,j,2), ...
              out.pdr(i,j,3));
    end
  end
  clear cleanup;

  det_path = fullfile(out.results_dir, 'monte_carlo_detection.csv');
  fid = fopen(det_path, 'w');
  if fid < 0
    error('run_analysis:ioError', 'Could not write %s', det_path);
  end
  cleanup = onCleanup(@() fclose(fid)); %#ok<NASGU>
  fprintf(fid, ['level,noise_scale,spoof_scale,replay_scale,' ...
                'nominal_fpr,spoof_tpr,replay_tpr,spoof_mae_s,' ...
                'replay_mae_s\n']);
  for level = 1:numel(out.detection.level_names)
    fprintf(fid, '%s,%.2f,%.2f,%.2f,%.6f,%.6f,%.6f,%.6f,%.6f\n', ...
            out.detection.level_names{level}, ...
            out.detection.noise_scale(level), ...
            out.detection.spoof_scale(level), ...
            out.detection.replay_scale(level), ...
            out.detection.fpr(level), ...
            out.detection.tpr_spoof(level), ...
            out.detection.tpr_replay(level), ...
            out.detection.mae_spoof(level), ...
            out.detection.mae_replay(level));
  end
  clear cleanup;

  analysis = out; %#ok<NASGU>
  save(fullfile(out.results_dir, 'monte_carlo_eccm.mat'), ...
       'analysis', '-v7');
end

% -------------------------------------------------------------------------
function cfg = apply_stress(cfg, noise_scale, spoof_scale, replay_scale)
% Scale sensor noise and attack payload strength without changing timing.
  s = cfg.sensors;
  s.current_noise_a = s.current_noise_a * noise_scale;
  s.current_offset_a = s.current_offset_a * noise_scale;
  s.current_gain_std = s.current_gain_std * noise_scale;
  s.rpm_noise_rpm = s.rpm_noise_rpm * noise_scale;
  s.gnss_noise_m = s.gnss_noise_m * noise_scale;
  s.gnss_multipath_m = s.gnss_multipath_m * noise_scale;
  cfg.sensors = s;

  cfg.attack.spoof_rpm_gain = 1 + ...
      (cfg.attack.spoof_rpm_gain - 1) * spoof_scale;
  cfg.attack.spoof_rpm_offset_rpm = ...
      cfg.attack.spoof_rpm_offset_rpm * spoof_scale;
  cfg.attack.spoof_rpm_surge_rpm = ...
      cfg.attack.spoof_rpm_surge_rpm * spoof_scale;
  cfg.attack.spoof_alt_offset_m = ...
      cfg.attack.spoof_alt_offset_m * spoof_scale;
  cfg.attack.spoof_alt_drift_mps = ...
      cfg.attack.spoof_alt_drift_mps * spoof_scale;
  cfg.attack.spoof_xy_offset_m = ...
      cfg.attack.spoof_xy_offset_m * spoof_scale;

  cfg.attack.replay_channel_shift = max(1, ...
      round(cfg.attack.replay_channel_shift * replay_scale));
  cfg.attack.replay_timestamp_jitter_s = ...
      cfg.attack.replay_timestamp_jitter_s * replay_scale;
  cfg.attack.replay_backstep_s = ...
      cfg.attack.replay_backstep_s * replay_scale;
  if replay_scale < 1
    cfg.attack.replay_backstep_period = 61;
    cfg.attack.replay_duplicate_period = 71;
  elseif replay_scale > 1
    cfg.attack.replay_backstep_period = 29;
    cfg.attack.replay_duplicate_period = 37;
  end
end

% -------------------------------------------------------------------------
function render_monte_carlo_plot(out)
  configure_headless_graphics();
  ensure_parent(out.image_path);

  fig = figure('visible', 'off', 'color', 'w', ...
               'position', [0, 0, 1600, 720]);
  cleanup = onCleanup(@() close_figure(fig)); %#ok<NASGU>

  % --- Panel 1: three receiver architectures, two jammer types. --------
  ax1 = subplot(1, 2, 1);
  colors = [0.80, 0.15, 0.12; ...   % fixed
            0.10, 0.35, 0.80; ...   % blind FHSS
            0.05, 0.55, 0.20];      % adaptive
  markers = {'o', 's', '^'};
  labels = cell(1, 6);
  hold(ax1, 'on');
  idx = 0;
  for j = 1:numel(out.jammer_types)
    if j == 1
      line_style = '-';
    else
      line_style = '--';
    end
    for arch = 1:3
      idx = idx + 1;
      plot(ax1, out.jsr_db, out.pdr(:, j, arch), ...
          [line_style, markers{arch}], 'color', colors(arch,:), ...
          'markerfacecolor', colors(arch,:), 'markersize', 5, ...
          'linewidth', 1.2);
      labels{idx} = sprintf('%s / %s', ...
          strrep(out.jammer_types{j}, '_', ' '), ...
          architecture_name(arch));
    end
  end
  hold(ax1, 'off');
  grid(ax1, 'on');
  xlim(ax1, [min(out.jsr_db) - 1, max(out.jsr_db) + 1]);
  ylim(ax1, [0, 1.05]);
  xlabel(ax1, 'JSR [dB]');
  ylabel(ax1, 'mean PDR');
  title(ax1, sprintf('Experiment A: PDR vs JSR (%d seeds/cell)', ...
        out.seeds_per_pdr_cell), 'interpreter', 'none');
  legend(ax1, labels, 'location', 'southwest');

  % --- Panel 2: detection rates and localization error. -----------------
  ax2 = subplot(1, 2, 2);
  rates = [out.detection.fpr(:), out.detection.tpr_spoof(:), ...
           out.detection.tpr_replay(:)];
  mae = [out.detection.mae_spoof(:), out.detection.mae_replay(:)];
  hb = bar(ax2, 1:numel(out.detection.level_names), rates, 'grouped');
  hold(ax2, 'on');
  set(hb(1), 'facecolor', [0.82, 0.22, 0.18]);
  set(hb(2), 'facecolor', [0.12, 0.42, 0.78]);
  set(hb(3), 'facecolor', [0.18, 0.62, 0.28]);
  set(ax2, 'xtick', 1:numel(out.detection.level_names), ...
      'xticklabel', out.detection.level_names, 'ylim', [0, 1.05], ...
      'xlim', [0.5, numel(out.detection.level_names) + 0.5]);
  xlabel(ax2, 'stress level');
  ylabel(ax2, 'rate');
  title(ax2, 'Experiment B: spoof/replay detection', ...
        'interpreter', 'none');
  legend(ax2, {'Nominal FPR', 'Spoof TPR', 'Replay TPR'}, ...
         'location', 'northwest');
  grid(ax2, 'on');
  hold(ax2, 'off');

  % Twin axes for the localization error, robust with the gnuplot toolkit.
  finite_mae = mae(isfinite(mae));
  if isempty(finite_mae)
    mae_ymax = 1;
  else
    mae_ymax = max(0.02, 1.25*max(finite_mae));
  end
  axr = axes('position', get(ax2, 'position'), 'color', 'none', ...
             'yaxislocation', 'right', 'xtick', [], ...
             'xlim', [0.5, numel(out.detection.level_names) + 0.5], ...
             'ylim', [0, mae_ymax]);
  hold(axr, 'on');
  plot(axr, 1:numel(out.detection.level_names), mae(:,1), ...
       'k-o', 'linewidth', 1.2);
  plot(axr, 1:numel(out.detection.level_names), mae(:,2), ...
       'm--s', 'linewidth', 1.2);
  hold(axr, 'off');
  ylabel(axr, 'localization MAE [s]');
  legend(axr, {'Spoof MAE', 'Replay MAE'}, 'location', 'northeast');

  set(fig, 'paperunits', 'inches', 'paperposition', [0, 0, 16, 7.2]);
  print(fig, out.image_path, '-dpng', '-r120');
  close(fig);
end

% -------------------------------------------------------------------------
function name = architecture_name(index)
  switch index
    case 1
      name = 'fixed';
    case 2
      name = 'FHSS';
    case 3
      name = 'adaptive';
    otherwise
      name = 'unknown';
  end
end

% -------------------------------------------------------------------------
function ensure_dir(path)
  if exist(path, 'dir') ~= 7
    mkdir(path);
  end
end

% -------------------------------------------------------------------------
function ensure_parent(path)
  parent = fileparts(path);
  if ~isempty(parent)
    ensure_dir(parent);
  end
end

% -------------------------------------------------------------------------
function close_figure(fig)
  if ishandle(fig)
    close(fig);
  end
end
