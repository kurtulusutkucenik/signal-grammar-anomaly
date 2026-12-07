function out_path = render_eccm_report(report, out_path)
% RENDER_ECCM_REPORT  Four-panel ECCM + physical/grammar telemetry showcase.
%
%   OUT_PATH = RENDER_ECCM_REPORT(REPORT, OUT_PATH) draws a high-resolution
%   PNG with four panels:
%     1. time-frequency FHSS channel matrix with JSR/spectrum and the
%        quarantine (blacklist) markers,
%     2. fixed-frequency vs blind FHSS vs adaptive-blacklist PDR and
%        effective SNR,
%     3. measured Hall RPM vs ACS712/back-EMF estimated RPM plus the
%        physical-residual z score peak,
%     4. SAX/Markov Shannon surprise and the combined anomaly score with the
%        localized attack window.
%
%   REPORT is a struct with:
%     cfg               configuration (DEFAULT_CFG)
%     telemetry         telemetry struct used by the grammar detector
%     eccm_telemetry    telemetry struct used by ECCM (defaults to telemetry)
%     eccm              ECCM_FHSS result
%     grammar           GRAMMAR_DETECTOR result
%     title             optional figure title
%
%   The separate ECCM and grammar telemetry fields allow `make demo` to show
%   a jamming scenario in panels 1-2 and a spoofing scenario in panels 3-4,
%   while `detect --plot` simply passes one telemetry struct for both.
%
%   See also CONFIGURE_HEADLESS_GRAPHICS, CLI_ECCM.

  if (nargin < 2) || isempty(out_path)
    out_path = fullfile(pwd, 'eccm_report.png');
  end
  if ~isstruct(report)
    error('render_eccm_report:invalidReport', ...
          'REPORT must be a struct.');
  end

  cfg = report_get(report, 'cfg', default_cfg());
  grammar = report_get(report, 'grammar', []);
  eccm = report_get(report, 'eccm', []);
  tm_grammar = report_get(report, 'telemetry', []);
  tm_eccm = report_get(report, 'eccm_telemetry', tm_grammar);
  title_text = report_get(report, 'title', ...
      'Signal Grammar Anomaly: ECCM + Physical/SAX Evidence');

  if ~isstruct(grammar) || ~isstruct(eccm) || ...
     ~isstruct(tm_grammar) || ~isstruct(tm_eccm)
    error('render_eccm_report:invalidReport', ...
          'REPORT must contain ECCM, grammar and telemetry results.');
  end

  ensure_parent(out_path);
  configure_headless_graphics();

  fig = figure('visible', 'off', 'color', 'w', ...
               'position', [0, 0, 1600, 1200]);
  cleanup = onCleanup(@() close_figure(fig)); %#ok<NASGU>

  % ---------------------------------------------------------------------
  % Panel 1: FHSS channel / JSR time-frequency matrix.
  % ---------------------------------------------------------------------
  ax1 = subplot(2, 2, 1);
  t_e = tm_eccm.t(:);
  n_ch = size(eccm.jsr_est, 2);
  imagesc(t_e, 1:n_ch, eccm.jsr_est');
  set(ax1, 'ydir', 'normal');
  axis(ax1, 'xy');
  colormap(ax1, jet(64));
  caxis(ax1, [-16, 24]);
  cb = colorbar(ax1);
  ylabel(cb, 'JSR [dB]');
  hold(ax1, 'on');
  ch_e = tm_eccm.channel_index(:);
  plot(ax1, t_e, ch_e, 'c-', 'linewidth', 0.55);
  blacklisted = any(eccm.blacklist_mask, 2);
  if any(blacklisted)
    plot(ax1, t_e(blacklisted), ch_e(blacklisted), 'rx', ...
         'markersize', 3, 'linewidth', 0.6);
  end
  ever_blacklisted = find(any(eccm.blacklist_mask, 1));
  if ~isempty(ever_blacklisted)
    plot(ax1, repmat(t_e(1), 1, numel(ever_blacklisted)), ...
         ever_blacklisted, 'r>', 'markersize', 4, 'linewidth', 0.7);
  end
  hold(ax1, 'off');
  xlim(ax1, [t_e(1), t_e(end)]);
  ylim(ax1, [0.5, n_ch + 0.5]);
  xlabel(ax1, 'time [s]');
  ylabel(ax1, 'FHSS channel');
  scenario_label = 'external';
  if isfield(tm_eccm, 'meta') && isfield(tm_eccm.meta, 'scenario') && ...
     ~isempty(tm_eccm.meta.scenario)
    scenario_label = char(tm_eccm.meta.scenario);
  end
  title(ax1, sprintf('FHSS hops / jammer spectrum: %s (%s)', ...
        char(eccm_label(eccm, 'jammer_type')), scenario_label), ...
        'interpreter', 'none');
  % The cyan trajectory is the active hop; red x marks a quarantined hop.

  % ---------------------------------------------------------------------
  % Panel 2: PDR and effective SNR comparison.
  % ---------------------------------------------------------------------
  ax2 = subplot(2, 2, 2);
  pdr = [eccm.pdr_fixed, eccm.pdr_fhss, eccm.pdr_adaptive];
  snr = [eccm.snr_eff_fixed, eccm.snr_eff_fhss, eccm.snr_eff_adaptive];
  pdr(~isfinite(pdr)) = 0;
  snr(~isfinite(snr)) = 0;
  [ax2, h_bar, h_snr] = plotyy(ax2, 1:3, pdr, 1:3, snr, @bar, @plot);
  set(h_bar, 'facecolor', [0.20, 0.48, 0.78], 'edgecolor', 'none');
  set(h_snr, 'color', [0.85, 0.25, 0.10], 'linewidth', 1.8, ...
      'marker', 'o', 'markerfacecolor', [0.85, 0.25, 0.10], ...
      'markersize', 6);
  set(ax2(1), 'ylim', [0, 1.08], 'ytick', 0:0.2:1);
  set(ax2(2), 'ylim', [max(0, min(snr) - 2), max(snr) + 2]);
  set(ax2(1), 'xtick', 1:3, ...
      'xticklabel', {'Fixed', 'Blind FHSS', 'Adaptive'});
  set(ax2(2), 'xtick', []);
  ylabel(ax2(1), 'PDR');
  ylabel(ax2(2), 'effective SNR [dB]');
  grid(ax2(1), 'on');
  for k = 1:3
    text(ax2(1), k, min(1.04, pdr(k) + 0.04), sprintf('%.3f', pdr(k)), ...
         'horizontalalignment', 'center', 'fontsize', 9);
  end
  title(ax2(1), 'PDR / effective SNR: fixed vs FHSS vs adaptive', ...
        'interpreter', 'none');
  text(ax2(1), 0.03, 1.02, ...
       sprintf('SNR: %.1f / %.1f / %.1f dB', snr(1), snr(2), snr(3)), ...
       'units', 'normalized', 'fontsize', 8);

  % ---------------------------------------------------------------------
  % Panel 3: Hall RPM, estimated RPM and physical residual z score.
  % ---------------------------------------------------------------------
  ax3 = subplot(2, 2, 3);
  t_g = tm_grammar.t(:);
  rpm_meas = tm_grammar.rpm(:);
  omega_est = (tm_grammar.cmd_voltage_v(:) - ...
               cfg.actuator.R*tm_grammar.current_a(:)) / cfg.actuator.K_e;
  rpm_est = omega_est*60/(2*pi)*cfg.actuator.gear_ratio;
  score = grammar.physical_score_trace(:);
  [ax3, h_rpm, h_score] = plotyy(ax3, t_g, [rpm_meas, rpm_est], ...
                                t_g, score, @plot, @plot);
  set(h_rpm(1), 'color', [0.12, 0.35, 0.70], 'linewidth', 1.0);
  set(h_rpm(2), 'color', [0.05, 0.60, 0.30], 'linewidth', 1.0, ...
      'linestyle', '--');
  set(h_score, 'color', [0.70, 0.10, 0.10], 'linewidth', 0.7);
  ylabel(ax3(1), 'RPM');
  ylabel(ax3(2), 'physical z score');
  xlabel(ax3(1), 'time [s]');
  xlim(ax3(1), [t_g(1), t_g(end)]);
  xlim(ax3(2), [t_g(1), t_g(end)]);
  grid(ax3(1), 'on');
  hold(ax3(1), 'on');
  hold(ax3(2), 'on');
  win = grammar.anomaly_window_s;
  if numel(win) == 2 && all(isfinite(win))
    yl = ylim(ax3(1));
    plot(ax3(1), [win(1), win(1)], yl, 'm--', 'linewidth', 1.0);
    plot(ax3(1), [win(2), win(2)], yl, 'm--', 'linewidth', 1.0);
    yl2 = ylim(ax3(2));
    plot(ax3(2), [win(1), win(1)], yl2, 'm--', 'linewidth', 1.0);
    plot(ax3(2), [win(2), win(2)], yl2, 'm--', 'linewidth', 1.0);
    text(ax3(1), win(1), 0.94*yl(2), ' attack window', ...
         'color', [0.55, 0.0, 0.55], 'fontsize', 8, ...
         'verticalalignment', 'top');
  end
  hold(ax3(1), 'off');
  hold(ax3(2), 'off');
  title(ax3(1), sprintf('Physical consistency: Hall RPM vs ACS712-derived RPM (%s)', ...
        char(eccm_label(grammar, 'attack_type'))), 'interpreter', 'none');
  % Blue = measured Hall RPM, green dashed = back-EMF/current estimate,
  % red = calibration-normalized physical residual score.

  % ---------------------------------------------------------------------
  % Panel 4: SAX/Markov surprise and combined anomaly score.
  % ---------------------------------------------------------------------
  ax4 = subplot(2, 2, 4);
  wt = grammar.window_end_s(:);
  surprise = grammar.surprise_trace(:);
  combined = grammar.anomaly_score_trace(:);
  [ax4, h_surprise, h_comb] = plotyy(ax4, wt, surprise, wt, combined, ...
                                     @plot, @plot);
  set(h_surprise, 'color', [0.20, 0.40, 0.80], 'linewidth', 1.0);
  set(h_comb, 'color', [0.85, 0.45, 0.05], 'linewidth', 0.9, ...
      'linestyle', '--');
  ylabel(ax4(1), 'Shannon surprise [bit]');
  ylabel(ax4(2), 'combined score');
  xlabel(ax4(1), 'time [s]');
  xlim(ax4(1), [wt(1), wt(end)]);
  xlim(ax4(2), [wt(1), wt(end)]);
  grid(ax4(1), 'on');
  hold(ax4(1), 'on');
  hold(ax4(2), 'on');
  if isfield(grammar, 'surprise_baseline') && isfinite(grammar.surprise_baseline)
    plot(ax4(1), [wt(1), wt(end)], ...
         [grammar.surprise_baseline, grammar.surprise_baseline], ...
         'k:', 'linewidth', 0.8);
  end
  if numel(win) == 2 && all(isfinite(win))
    yl = ylim(ax4(1));
    plot(ax4(1), [win(1), win(1)], yl, 'm--', 'linewidth', 1.0);
    plot(ax4(1), [win(2), win(2)], yl, 'm--', 'linewidth', 1.0);
    yl2 = ylim(ax4(2));
    plot(ax4(2), [win(1), win(1)], yl2, 'm--', 'linewidth', 1.0);
    plot(ax4(2), [win(2), win(2)], yl2, 'm--', 'linewidth', 1.0);
  end
  hold(ax4(1), 'off');
  hold(ax4(2), 'off');
  title(ax4(1), 'SAX/Markov surprise and combined anomaly window', ...
        'interpreter', 'none');

  % ---------------------------------------------------------------------
  % Overall title and PNG export.
  % ---------------------------------------------------------------------
  try
    annotation(fig, 'textbox', [0.02, 0.965, 0.96, 0.03], ...
               'string', title_text, 'edgecolor', 'none', ...
               'horizontalalignment', 'center', ...
               'fontsize', 13, 'fontweight', 'bold', ...
               'interpreter', 'none');
  catch
    % annotation is optional; gnuplot builds without it still render.
  end
  set(fig, 'paperunits', 'inches', 'paperposition', [0, 0, 16, 12]);
  print(fig, out_path, '-dpng', '-r120');
  close(fig);
end

% -------------------------------------------------------------------------
function value = report_get(report, name, fallback)
  if isfield(report, name) && ~isempty(report.(name))
    value = report.(name);
  else
    value = fallback;
  end
end

% -------------------------------------------------------------------------
function value = eccm_label(result, name)
  if isfield(result, name) && ~isempty(result.(name))
    value = result.(name);
  else
    value = 'unknown';
  end
end

% -------------------------------------------------------------------------
function ensure_parent(path)
  parent = fileparts(path);
  if ~isempty(parent) && exist(parent, 'dir') ~= 7
    mkdir(parent);
  end
end

% -------------------------------------------------------------------------
function close_figure(fig)
  if ishandle(fig)
    close(fig);
  end
end
