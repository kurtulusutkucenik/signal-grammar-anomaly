function res = grammar_detector(tel, cfg, eccm_res)
% GRAMMAR_DETECTOR  Physical residual + SAX/Markov telemetry anomaly detector.
%
%   RES = GRAMMAR_DETECTOR(TEL, CFG) consumes one telemetry frame set from
%   SYNTH_TELEMETRY and returns the deterministic Phase-3 detector result.
%   RES = GRAMMAR_DETECTOR(TEL, CFG, ECCM_RES) additionally uses the Phase-2
%   ECCM result as a jamming-context guard; ECCM_RES is optional and may be
%   empty or omitted.
%
%   Layer A - physical observer residuals (all N-by-1):
%     RES.res_mech   angular acceleration vs. measured-current torque
%     RES.res_elec   v_cmd vs. R*i_meas + K_e*omega_meas
%     RES.res_kin    vertical acceleration vs. propeller thrust model
%     RES.residuals.raw / .z / .calibration_mean / .calibration_std
%     RES.physical_score_trace   RMS of the three calibration z-scores
%
%   Layer B - SAX symbolic grammar:
%     RES.sax.symbols          Nwin-by-(3*paa_segments) character words
%     RES.sax.codes            Nwin-by-paa_segments-by-3 symbol indices
%     RES.sax.breakpoints      Gaussian SAX cut points
%     RES.surprise_trace       Shannon surprise [-log2 P(symbol | context)]
%     RES.anomaly_score_trace  combined physical + grammar score
%     RES.markov               Laplace-smoothed n-gram model/counts
%
%   Layer C - classification and localization:
%     RES.attack_detected      logical
%     RES.attack_type          'none' | 'telemetry_spoofing' | 'replay_attack'
%     RES.confidence           0..1
%     RES.anomaly_window_s     [t_start t_end] or [NaN NaN]
%     RES.attack_mask          N-by-1 logical localization
%     RES.replay_evidence      timestamp/FHSS-phase/stale-payload evidence
%     RES.jamming_context      Phase-2 guard and local jamming mask
%
%   The detector is deterministic and random-free apart from restoring the
%   random state used to reconstruct the seed-dependent FHSS phase reference.
%   Jamming scenarios are intentionally not classified as spoofing/replay;
%   packet loss is treated as missing telemetry, not as an attack payload.
%
%   See also SYNTH_TELEMETRY, ECCM_FHSS, DEFAULT_CFG.

  if (nargin < 1) || isempty(tel)
    error('grammar_detector:invalidTelemetry', ...
          'TEL must be a telemetry struct.');
  end
  if (nargin < 2) || isempty(cfg)
    cfg = default_cfg();
  end
  if (nargin < 3) || isempty(eccm_res)
    eccm_res = struct();
  end
  validate_inputs(tel, cfg, eccm_res);

  fs = cfg.sim.fs;
  g = cfg.grammar;
  a = cfg.actuator;
  N = numel(tel.t);
  t = tel.t(:);
  ok = logical(tel.packet_ok(:));

  % ---------------------------------------------------------------------
  % Layer A: electromechanical and kinematic residuals.
  % ---------------------------------------------------------------------
  omega = tel.rpm(:)*2*pi/60/a.gear_ratio;
  current = tel.current_a(:);
  voltage = tel.cmd_voltage_v(:);
  altitude = tel.altitude_m(:);

  smooth_n = max(1, round(g.derivative_smooth_s*fs));
  omega_acc = smooth_causal([0; diff(omega)]*fs, smooth_n);
  vz = smooth_causal([0; diff(altitude)]*fs, smooth_n);
  az = smooth_causal([0; diff(vz)]*fs, smooth_n);

  tau_e = a.K_t*current;
  tau_load = a.b*omega + a.b_load*omega.*abs(omega) + ...
             a.T_static*tanh(omega/a.omega_eps);
  res_mech = omega_acc - (tau_e - tau_load)/a.J;
  res_elec = voltage - (a.R*current + a.K_e*omega);
  res_kin = az - (a.K_thrust*omega.^2/a.mass_kg - a.g - ...
                  a.drag_vertical*vz);
  raw_residuals = [res_mech, res_elec, res_kin];

  cal_mask = (t <= g.calibration_s);
  if nnz(cal_mask) < 2
    error('grammar_detector:invalidConfig', ...
          'The calibration window must contain at least two frames.');
  end
  cal_mu = mean(raw_residuals(cal_mask, :), 1);
  cal_sigma = std(raw_residuals(cal_mask, :), 0, 1);
  cal_sigma = max(cal_sigma, 1e-9);
  residual_z = bsxfun(@rdivide, ...
                      bsxfun(@minus, raw_residuals, cal_mu), cal_sigma);
  residual_z_clipped = max(min(residual_z, g.z_clip), -g.z_clip);

  % Missing frames are filled with the last delivered sample before SAX
  % encoding; a jamming dropout must not look like a payload attack. The
  % physical score stays unclipped so a gross inconsistency is not hidden.
  residual_z_clipped = fill_missing(residual_z_clipped, ok, zeros(1, 3));
  physical_score = sqrt(mean(residual_z.^2, 2));
  physical_event = (physical_score > g.physical_warn_z) & ok;

  % ---------------------------------------------------------------------
  % Layer B: SAX words and Laplace-smoothed Markov n-grams.
  % ---------------------------------------------------------------------
  win = max(2, round(g.word_window_s*fs));
  hop = max(1, round(g.window_hop_s*fs));
  if N < win
    error('grammar_detector:invalidTelemetry', ...
          'TEL is shorter than one SAX window.');
  end
  starts = (1:hop:(N-win+1))';
  ends = starts + win - 1;
  nwin = numel(starts);
  A = g.sax_alphabet;
  paa = g.paa_segments;
  breakpoints = gaussian_breakpoints(A);

  codes = zeros(nwin, paa, 3);
  for w = 1:nwin
    idx = starts(w):ends(w);
    for r = 1:3
      y = paa_reduce(residual_z_clipped(idx, r), paa);
      codes(w, :, r) = sax_encode(y, breakpoints);
    end
  end
  sax_symbols = char(zeros(nwin, 3*paa));
  for r = 1:3
    sax_symbols(:, (r-1)*paa + (1:paa)) = ...
        char('a' + codes(:, :, r) - 1);
  end

  cal_win = (t(ends) <= g.calibration_s);
  if nnz(cal_win) < g.ngram_order + 1
    error('grammar_detector:invalidConfig', ...
          'Calibration must provide at least ngram_order+1 SAX windows.');
  end

  order = g.ngram_order;
  alpha = g.laplace_alpha;
  models = cell(1, 3);
  trace_surprise = zeros(nwin, 3);
  for r = 1:3
    train_stream = reshape(codes(cal_win, :, r)', [], 1);
    model = train_ngram(train_stream, A, order, alpha);
    full_stream = reshape(codes(:, :, r)', [], 1);
    [model.log_probability, ~] = score_ngram(full_stream, model);
    models{r} = model;
    trace_surprise(:, r) = mean(reshape(model.log_probability, ...
                                        paa, nwin)', 2);
  end
  surprise_trace = mean(trace_surprise, 2);
  surprise_base = median(surprise_trace(cal_win));
  grammar_anomaly_trace = max(0, (surprise_trace - surprise_base) ./ ...
                                 g.surprise_warn);

  physical_window_trace = zeros(nwin, 1);
  valid_fraction_trace = zeros(nwin, 1);
  for w = 1:nwin
    idx = starts(w):ends(w);
    score = physical_score(idx);
    score(~ok(idx)) = 0;
    physical_window_trace(w) = max(score);
    valid_fraction_trace(w) = mean(ok(idx));
  end
  physical_anomaly_trace = physical_window_trace ./ g.physical_warn_z;
  anomaly_score_trace = sqrt(physical_anomaly_trace.^2 + ...
                             grammar_anomaly_trace.^2);

  % ---------------------------------------------------------------------
  % Layer C: replay/spoofing evidence, jamming guard and localization.
  % ---------------------------------------------------------------------
  ptime = tel.packet_time(:);
  dt_packet = [NaN; diff(ptime)];
  timestamp_bad = false(N, 1);
  timestamp_bad(2:end) = dt_packet(2:end) <= 0;
  duplicate_timestamp = false(N, 1);
  duplicate_timestamp(2:end) = dt_packet(2:end) == 0;

  [phase_bad, phase_available, phase_fraction] = ...
      channel_phase_evidence(tel, cfg);
  [stale_distance, stale_corr] = stale_payload_evidence(tel, cfg);
  stale_bad = isfinite(stale_distance) & ...
              (stale_distance <= g.replay_stale_tol_lsb);

  jamming = assess_jamming(tel, eccm_res, cfg);

  timestamp_global = nnz(timestamp_bad) >= ...
                     g.replay_min_timestamp_violations;
  phase_global = phase_available && ...
                 phase_fraction >= g.replay_phase_fraction;
  stale_global = mean(stale_bad(ok)) >= g.replay_stale_fraction;

  replay_support = timestamp_bad | stale_bad;
  if phase_available
    replay_support = replay_support | phase_bad;
  end
  replay_support = replay_support & ok & ~jamming.mask;
  replay_support = fill_short_gaps(replay_support, ...
                                   round(g.event_gap_s*fs));
  replay_support = sustain_mask(replay_support, fs, g.min_event_s);
  replay_support = replay_support & ~jamming.mask;

  replay_detected = (nnz(replay_support) >= g.replay_min_frames) && ...
                    (timestamp_global || phase_global || stale_global);

  spoof_support = physical_event & ~replay_support & ~jamming.mask;
  spoof_support = fill_short_gaps(spoof_support, round(g.event_gap_s*fs));
  spoof_support = sustain_mask(spoof_support, fs, g.min_event_s);
  spoof_support = spoof_support & ~jamming.mask;
  spoof_detected = nnz(spoof_support) >= g.spoof_min_frames;

  if replay_detected
    attack_type = 'replay_attack';
    attack_mask = replay_support;
  elseif spoof_detected
    attack_type = 'telemetry_spoofing';
    attack_mask = spoof_support;
  else
    attack_type = 'none';
    attack_mask = false(N, 1);
  end
  attack_detected = any(attack_mask);

  % ---------------------------------------------------------------------
  % Confidence, anomaly window and public result contract.
  % ---------------------------------------------------------------------
  confidence = 0;
  attack_start_s = NaN;
  attack_end_s = NaN;
  if attack_detected
    idx = find(attack_mask);
    attack_start_s = t(idx(1));
    attack_end_s = t(idx(end));

    physical_fraction = mean(physical_event(idx));
    if strcmp(attack_type, 'replay_attack')
      phase_score = 0;
      if phase_available
        phase_score = min(1, phase_fraction / ...
                          max(g.replay_phase_fraction, eps));
      end
      timestamp_score = min(1, nnz(timestamp_bad) / ...
                            max(g.replay_min_timestamp_violations, 1));
      stale_score = min(1, mean(stale_bad(ok)) / ...
                        max(g.replay_stale_fraction, eps));
      if phase_available
        confidence = 0.45*phase_score + 0.25*timestamp_score + ...
                     0.15*stale_score + 0.15*physical_fraction;
      else
        confidence = 0.45*timestamp_score + 0.30*stale_score + ...
                     0.25*physical_fraction;
      end
    else
      physical_magnitude = median(physical_score(idx)) / ...
                           (2*g.physical_warn_z);
      grammar_peak = 0;
      overlap = (t(ends) >= attack_start_s) & ...
                (t(starts) <= attack_end_s);
      if any(overlap)
        grammar_peak = max(grammar_anomaly_trace(overlap));
      end
      confidence = 0.65*min(1, physical_magnitude) + ...
                   0.25*physical_fraction + 0.10*min(1, grammar_peak);
    end
    confidence = max(0, min(1, confidence));
  end

  res = struct();
  res.t = t;
  res.fs = fs;
  res.res_mech = res_mech;
  res.res_elec = res_elec;
  res.res_kin = res_kin;
  res.residuals = struct('raw', raw_residuals, 'z', residual_z, ...
                         'z_clipped', residual_z_clipped, ...
                         'calibration_mean', cal_mu, ...
                         'calibration_std', cal_sigma, ...
                         'calibration_mask', cal_mask, ...
                         'physical_score', physical_score, ...
                         'physical_event', physical_event);
  res.physical_score_trace = physical_score;
  res.physical_window_trace = physical_window_trace;
  res.physical_anomaly_trace = physical_anomaly_trace;
  res.grammar_anomaly_trace = grammar_anomaly_trace;
  res.valid_fraction_trace = valid_fraction_trace;

  res.sax = struct();
  res.sax.alphabet = A;
  res.sax.breakpoints = breakpoints;
  res.sax.paa_segments = paa;
  res.sax.word_window_s = g.word_window_s;
  res.sax.window_hop_s = g.window_hop_s;
  res.sax.symbols = sax_symbols;
  res.sax.codes = codes;
  res.sax.window_start_s = t(starts);
  res.sax.window_end_s = t(ends);
  res.sax.calibration_mask = cal_win;
  res.sax.trace_surprise = trace_surprise;

  res.markov = struct();
  res.markov.order = order;
  res.markov.alphabet = A;
  res.markov.laplace_alpha = alpha;
  res.markov.models = models;
  res.markov.counts = models{1}.counts;
  res.markov.transition_counts = models{1}.counts;
  res.markov.total_counts = models{1}.total_counts;
  res.markov.log_probability = models{1}.log_probability;
  res.markov.calibration_windows = nnz(cal_win);
  res.surprise_trace = surprise_trace;
  res.surprise_baseline = surprise_base;
  res.anomaly_score_trace = anomaly_score_trace;
  res.window_start_s = t(starts);
  res.window_end_s = t(ends);

  res.replay_evidence = struct();
  res.replay_evidence.timestamp_bad = timestamp_bad;
  res.replay_evidence.timestamp_count = nnz(timestamp_bad);
  res.replay_evidence.duplicate_timestamp = duplicate_timestamp;
  res.replay_evidence.duplicate_count = nnz(duplicate_timestamp);
  res.replay_evidence.phase_bad = phase_bad;
  res.replay_evidence.phase_available = phase_available;
  res.replay_evidence.phase_fraction = phase_fraction;
  res.replay_evidence.stale_bad = stale_bad;
  res.replay_evidence.stale_distance_lsb = stale_distance;
  res.replay_evidence.stale_corr = stale_corr;
  res.replay_evidence.stale_fraction = mean(stale_bad(ok));
  res.replay_evidence.support = replay_support;

  res.spoof_evidence = struct();
  res.spoof_evidence.physical_event = physical_event;
  res.spoof_evidence.physical_fraction = mean(physical_event(ok));
  res.spoof_evidence.support = spoof_support;

  res.jamming_context = jamming;
  res.attack_detected = logical(attack_detected);
  res.attack_type = attack_type;
  res.confidence = confidence;
  res.attack_start_s = attack_start_s;
  res.attack_end_s = attack_end_s;
  res.anomaly_window_s = [attack_start_s, attack_end_s];
  res.attack_mask = logical(attack_mask);
  res.attack = logical(attack_mask);
  res.meta = struct('config_version', cfg.config_version, ...
                    'generator', 'grammar_detector', ...
                    'fs', fs, 'n_samples', N, 'n_windows', nwin, ...
                    'calibration_s', g.calibration_s, ...
                    'sax_alphabet', A, 'paa_segments', paa, ...
                    'ngram_order', order);
end

% -------------------------------------------------------------------------
function validate_inputs(tel, cfg, eccm_res)
  if ~isstruct(tel)
    error('grammar_detector:invalidTelemetry', 'TEL must be a struct.');
  end
  if ~isstruct(cfg) || ~isfield(cfg, 'grammar') || ...
     ~isfield(cfg, 'actuator') || ~isfield(cfg, 'sensors') || ...
     ~isfield(cfg, 'sim') || ~isfield(cfg, 'fhss')
    error('grammar_detector:invalidConfig', ...
          'CFG must be a configuration created by DEFAULT_CFG.');
  end
  if ~isempty(eccm_res) && ~isstruct(eccm_res)
    error('grammar_detector:invalidConfig', ...
          'ECCM_RES must be empty or a struct.');
  end

  fields = {'t', 'packet_time', 'cmd_voltage_v', 'current_a', 'rpm', ...
            'altitude_m', 'position_m', 'channel_index', 'packet_ok'};
  if ~isfield(tel, 't')
    error('grammar_detector:invalidTelemetry', 'TEL.t is required.');
  end
  N = numel(tel.t);
  if N < 3
    error('grammar_detector:invalidTelemetry', ...
          'TEL must contain at least three frames.');
  end
  for q = 1:numel(fields)
    name = fields{q};
    if ~isfield(tel, name)
      error('grammar_detector:invalidTelemetry', 'TEL.%s is required.', name);
    end
    if ~strcmp(name, 'position_m') && numel(tel.(name)) ~= N
      error('grammar_detector:invalidTelemetry', ...
            'TEL.%s must contain one value per frame.', name);
    end
  end
  if ~isequal(size(tel.position_m), [N 3])
    error('grammar_detector:invalidTelemetry', ...
          'TEL.position_m must be N-by-3.');
  end
  numeric = {'t', 'packet_time', 'cmd_voltage_v', 'current_a', 'rpm', ...
             'altitude_m', 'position_m', 'channel_index'};
  for q = 1:numel(numeric)
    if any(~isfinite(tel.(numeric{q})(:)))
      error('grammar_detector:invalidTelemetry', ...
            'TEL.%s must contain only finite values.', numeric{q});
    end
  end
  if any(diff(tel.t(:)) <= 0)
    error('grammar_detector:invalidTelemetry', ...
          'TEL.t must be strictly increasing.');
  end
  if any(tel.current_a(:) < 0) || any(tel.rpm(:) < 0)
    error('grammar_detector:invalidTelemetry', ...
          'TEL current and RPM must be non-negative.');
  end
  ok = tel.packet_ok(:);
  if ~(islogical(ok) || all(ok == 0 | ok == 1))
    error('grammar_detector:invalidTelemetry', ...
          'TEL.packet_ok must be logical or binary.');
  end
  ch = tel.channel_index(:);
  if any(ch ~= fix(ch)) || any(ch < 1) || ...
     any(ch > cfg.fhss.n_channels)
    error('grammar_detector:invalidTelemetry', ...
          'TEL.channel_index must contain integers inside the FHSS band.');
  end

  g = cfg.grammar;
  grammar_fields = {'sax_alphabet', 'paa_segments', 'word_window_s', ...
                    'window_hop_s', 'ngram_order', 'calibration_s', ...
                    'laplace_alpha', 'derivative_smooth_s', 'z_clip', ...
                    'physical_warn_z', 'surprise_warn', 'anomaly_warn', ...
                    'min_event_s', 'event_gap_s', ...
                    'replay_stale_min_lag_s', 'replay_stale_max_lag_s', ...
                    'replay_stale_tol_lsb', 'replay_stale_fraction', ...
                    'replay_phase_fraction', 'replay_min_frames', ...
                    'replay_min_timestamp_violations', ...
                    'jamming_loss_fraction', 'jamming_min_frames', ...
                    'jamming_guard_s', 'spoof_min_frames'};
  for q = 1:numel(grammar_fields)
    if ~isfield(g, grammar_fields{q})
      error('grammar_detector:invalidConfig', ...
            'CFG.grammar.%s is required.', grammar_fields{q});
    end
  end
  if ~isscalar(cfg.sim.fs) || ~isfinite(cfg.sim.fs) || cfg.sim.fs <= 0
    error('grammar_detector:invalidConfig', 'CFG.sim.fs must be positive.');
  end
  if ~isscalar(cfg.fhss.n_channels) || ...
     cfg.fhss.n_channels ~= fix(cfg.fhss.n_channels) || ...
     cfg.fhss.n_channels < 2
    error('grammar_detector:invalidConfig', ...
          'CFG.fhss.n_channels must be an integer >= 2.');
  end
  if g.sax_alphabet ~= fix(g.sax_alphabet) || ...
     g.sax_alphabet < 3 || g.sax_alphabet > 10 || ...
     g.paa_segments ~= fix(g.paa_segments) || g.paa_segments < 2 || ...
     g.ngram_order ~= fix(g.ngram_order) || ...
     g.ngram_order < 2 || g.ngram_order > 5
    error('grammar_detector:invalidConfig', ...
          'CFG.grammar alphabet/PAA/n-gram dimensions are invalid.');
  end
  if ~isscalar(g.word_window_s) || g.word_window_s <= 0 || ...
     ~isscalar(g.window_hop_s) || g.window_hop_s <= 0 || ...
     g.window_hop_s > g.word_window_s || ...
     ~isscalar(g.calibration_s) || ...
     g.calibration_s < g.word_window_s + g.window_hop_s || ...
     g.calibration_s >= numel(tel.t)/cfg.sim.fs
    error('grammar_detector:invalidConfig', ...
          'CFG.grammar window/calibration timing is invalid.');
  end
  if g.paa_segments > round(g.word_window_s*cfg.sim.fs)
    error('grammar_detector:invalidConfig', ...
          'CFG.grammar.paa_segments does not fit one SAX window.');
  end
  positive = {'laplace_alpha', 'z_clip', 'physical_warn_z', ...
              'surprise_warn', 'anomaly_warn', 'min_event_s'};
  for q = 1:numel(positive)
    if ~isscalar(g.(positive{q})) || ~isfinite(g.(positive{q})) || ...
       g.(positive{q}) <= 0
      error('grammar_detector:invalidConfig', ...
            'CFG.grammar.%s must be positive.', positive{q});
    end
  end
  if g.event_gap_s < 0 || g.derivative_smooth_s < 0 || ...
     g.replay_stale_min_lag_s < 0 || ...
     g.replay_stale_max_lag_s <= g.replay_stale_min_lag_s || ...
     g.replay_stale_tol_lsb < 0 || ...
     g.replay_stale_fraction <= 0 || g.replay_stale_fraction > 1 || ...
     g.replay_phase_fraction <= 0 || g.replay_phase_fraction > 1 || ...
     g.replay_min_frames < 1 || ...
     g.replay_min_frames ~= fix(g.replay_min_frames) || ...
     g.replay_min_timestamp_violations < 1 || ...
     g.replay_min_timestamp_violations ~= ...
     fix(g.replay_min_timestamp_violations) || ...
     g.jamming_loss_fraction <= 0 || g.jamming_loss_fraction > 1 || ...
     g.jamming_min_frames < 1 || ...
     g.jamming_min_frames ~= fix(g.jamming_min_frames) || ...
     g.jamming_guard_s < 0 || g.spoof_min_frames < 1 || ...
     g.spoof_min_frames ~= fix(g.spoof_min_frames)
    error('grammar_detector:invalidConfig', ...
          'CFG.grammar detector thresholds are out of range.');
  end
  sensor_lsb = {'current_lsb_a', 'rpm_lsb_rpm', 'gnss_lsb_m'};
  for q = 1:numel(sensor_lsb)
    if ~isfield(cfg.sensors, sensor_lsb{q}) || ...
       cfg.sensors.(sensor_lsb{q}) <= 0
      error('grammar_detector:invalidConfig', ...
            'CFG.sensors.%s must be positive.', sensor_lsb{q});
    end
  end
  actuator = {'J', 'b', 'K_t', 'K_e', 'R', 'b_load', 'T_static', ...
              'omega_eps', 'gear_ratio', 'mass_kg', 'g', 'K_thrust', ...
              'drag_vertical'};
  for q = 1:numel(actuator)
    if ~isfield(cfg.actuator, actuator{q}) || ...
       ~isscalar(cfg.actuator.(actuator{q})) || ...
       ~isfinite(cfg.actuator.(actuator{q})) || ...
       cfg.actuator.(actuator{q}) <= 0
      error('grammar_detector:invalidConfig', ...
            'CFG.actuator.%s must be positive.', actuator{q});
    end
  end
end



% -------------------------------------------------------------------------
function breaks = gaussian_breakpoints(alphabet)
% Gaussian quantile cut points for the SAX alphabet ('a'..alphabet).
  p = ((1:alphabet-1)' / alphabet);
  breaks = sqrt(2)*erfinv(2*p - 1);
end

% -------------------------------------------------------------------------
function y = paa_reduce(x, segments)
% Piecewise Aggregate Approximation of one window.
  x = x(:);
  n = numel(x);
  edges = round(linspace(0, n, segments + 1));
  y = zeros(1, segments);
  for j = 1:segments
    lo = min(edges(j) + 1, n);
    hi = max(lo, min(edges(j+1), n));
    y(j) = mean(x(lo:hi));
  end
end

% -------------------------------------------------------------------------
function code = sax_encode(y, breaks)
% Map PAA values to 1..alphabet using the Gaussian cut points.
  alphabet = numel(breaks) + 1;
  code = 1 + sum(bsxfun(@gt, y(:), breaks(:)'), 2);
  code = min(max(code, 1), alphabet);
  code = code(:)';
end

% -------------------------------------------------------------------------
function y = smooth_causal(x, n)
% Causal moving average used by noisy derivative estimates.
  if n <= 1
    y = x;
  else
    y = filter(ones(n, 1)/n, 1, x);
  end
end

% -------------------------------------------------------------------------
function y = fill_missing(x, valid, fallback)
% Last-observation-carried-forward for frames lost to jamming.
  y = x;
  [N, C] = size(x);
  fallback = fallback(:)';
  valid = logical(valid(:));
  for c = 1:C
    last = fallback(min(c, numel(fallback)));
    for k = 1:N
      if valid(k)
        y(k, c) = x(k, c);
      else
        y(k, c) = last;
      end
      last = y(k, c);
    end
  end
end

% -------------------------------------------------------------------------
function y = fill_short_gaps(x, gap)
% Bridge evidence gaps no longer than GAP samples.
  y = logical(x(:));
  if gap <= 0 || ~any(y)
    return;
  end
  idx = find(y);
  for k = 2:numel(idx)
    if (idx(k) - idx(k-1) - 1) <= gap
      y(idx(k-1):idx(k)) = true;
    end
  end
end

% -------------------------------------------------------------------------
function y = sustain_mask(x, fs, min_s)
% Require half of a minimum-duration window to be evidence.
  x = logical(x(:));
  m = max(1, round(min_s*fs));
  if m <= 1
    y = x;
    return;
  end
  counts = filter(ones(m, 1), 1, double(x));
  y = counts >= max(1, round(0.5*m));
end

% -------------------------------------------------------------------------
function model = train_ngram(stream, alphabet, order, alpha)
% Laplace-smoothed Markov n-gram counts for context lengths 0..order-1.
  stream = stream(:);
  model = struct();
  model.alphabet = alphabet;
  model.order = order;
  model.alpha = alpha;
  model.counts = cell(1, order);
  model.total_counts = zeros(1, order);
  model.log_probability = [];
  for n = 0:order-1
    model.counts{n+1} = zeros(alphabet^n, alphabet);
  end
  for pos = 1:numel(stream)
    sym = stream(pos);
    max_context = min(order-1, pos-1);
    for n = 0:max_context
      code = encode_context(stream(pos-n:pos-1), alphabet);
      model.counts{n+1}(code+1, sym) = ...
          model.counts{n+1}(code+1, sym) + 1;
    end
  end
  for n = 1:order
    model.total_counts(n) = sum(model.counts{n}(:));
  end
end

% -------------------------------------------------------------------------
function [logp, prob] = score_ngram(stream, model)
% Highest-order available context with deterministic backoff.
  stream = stream(:);
  alphabet = model.alphabet;
  order = model.order;
  alpha = model.alpha;
  logp = zeros(numel(stream), 1);
  prob = zeros(numel(stream), 1);
  for pos = 1:numel(stream)
    sym = stream(pos);
    p = NaN;
    for n = min(order-1, pos-1):-1:0
      code = encode_context(stream(pos-n:pos-1), alphabet);
      row = model.counts{n+1}(code+1, :);
      total = sum(row);
      if total > 0
        p = (row(sym) + alpha) / (total + alpha*alphabet);
        break;
      end
    end
    if ~isfinite(p) || p <= 0
      p = 1/alphabet;
    end
    prob(pos) = p;
    logp(pos) = -log2(p);
  end
end

% -------------------------------------------------------------------------
function code = encode_context(context, alphabet)
% Base-alphabet integer code for a context of length 0..order-1.
  code = 0;
  for k = 1:numel(context)
    code = code*alphabet + (context(k) - 1);
  end
end


% -------------------------------------------------------------------------
function [mismatch, available, fraction] = channel_phase_evidence(tel, cfg)
% Compare the observed hop phase with the seed-dependent nominal plan.
  N = numel(tel.t);
  mismatch = false(N, 1);
  available = false;
  fraction = 0;
  if ~isfield(tel, 'meta') || ~isfield(tel.meta, 'seed')
    return;
  end
  seed = tel.meta.seed;
  if ~isscalar(seed) || ~isfinite(seed) || seed < 0 || seed ~= fix(seed)
    return;
  end
  if ~isfield(cfg.fhss, 'sequence_mode') || ...
     ~strcmp(cfg.fhss.sequence_mode, 'permutation')
    return;
  end
  n_ch = cfg.fhss.n_channels;
  old_state = rand('state');
  cleanup = onCleanup(@() rand('state', old_state));
  rand('state', double(seed));
  n_blocks = ceil(N/n_ch);
  seq = zeros(n_blocks*n_ch, 1);
  for b = 1:n_blocks
    seq((b-1)*n_ch + (1:n_ch)) = randperm(n_ch)(:);
  end
  rand('state', old_state);
  clear cleanup;
  expected = seq(1:N);
  mismatch = tel.channel_index(:) ~= expected;
  available = true;
  fraction = mean(mismatch);
end

% -------------------------------------------------------------------------
function [distance, corr] = stale_payload_evidence(tel, cfg)
% Delayed payload matching: a replayed frame equals a sample recorded at
% least replay_stale_min_lag_s earlier, after sensor-LSB normalisation.
  N = numel(tel.t);
  distance = Inf(N, 1);
  lsb = [cfg.sensors.current_lsb_a, cfg.sensors.rpm_lsb_rpm, ...
         cfg.sensors.gnss_lsb_m];
  lsb = max(lsb, 1e-9);
  payload = [tel.current_a(:)/lsb(1), tel.rpm(:)/lsb(2), ...
             tel.position_m(:,1)/lsb(3), tel.position_m(:,2)/lsb(3), ...
             tel.position_m(:,3)/lsb(3)];
  min_lag = max(0, round(cfg.grammar.replay_stale_min_lag_s*cfg.sim.fs));
  max_lag = min(round(cfg.grammar.replay_stale_max_lag_s*cfg.sim.fs), ...
                N - 1);
  for lag = min_lag:max_lag
    idx = (lag+1):N;
    delta = sum(abs(payload(idx, :) - payload(1:(N-lag), :)), 2);
    distance(idx) = min(distance(idx), delta);
  end
  corr = zeros(N, 1);
  valid = isfinite(distance);
  scale = max(cfg.grammar.replay_stale_tol_lsb, 0.5);
  corr(valid) = exp(-distance(valid)/scale);
end
% -------------------------------------------------------------------------
function jam = assess_jamming(tel, eccm_res, cfg)
% Build a jamming guard from the optional ECCM result and observed loss.
  N = numel(tel.t);
  jam = struct('detected', false, 'jammer_type', 'none', ...
               'confidence', 0, 'window_s', [NaN NaN], ...
               'mask', false(N, 1), 'source', 'none', ...
               'loss_fraction', 0);
  g = cfg.grammar;

  if isstruct(eccm_res) && isfield(eccm_res, 'jammer_detected') && ...
     logical(eccm_res.jammer_detected)
    jam.detected = true;
    if isfield(eccm_res, 'jammer_type')
      jam.jammer_type = char(eccm_res.jammer_type);
    end
    if isfield(eccm_res, 'jamming_confidence')
      jam.confidence = eccm_res.jamming_confidence;
    end
    if isfield(eccm_res, 'jamming_window_s')
      w = eccm_res.jamming_window_s;
      if numel(w) == 2 && all(isfinite(w))
        jam.window_s = w(:)';
        jam.mask = (tel.t(:) >= w(1)) & (tel.t(:) <= w(2));
      end
    end
    jam.source = 'eccm';
  end

  ok = logical(tel.packet_ok(:));
  win = max(1, round(0.5*cfg.sim.fs));
  loss = filter(ones(win, 1)/win, 1, double(~ok));
  jam.loss_fraction = max(loss);
  hit = loss >= g.jamming_loss_fraction;
  if nnz(hit) >= g.jamming_min_frames
    jam.detected = true;
    jam.mask = jam.mask | hit;
    if strcmp(jam.jammer_type, 'none')
      jam.jammer_type = 'unknown';
    end
    if strcmp(jam.source, 'none')
      jam.source = 'telemetry';
    else
      jam.source = 'eccm+telemetry';
    end
  end

  if jam.detected
    guard = max(1, round(g.jamming_guard_s*cfg.sim.fs));
    jam.mask = conv(double(jam.mask), ones(2*guard + 1, 1), 'same') > 0;
    idx = find(jam.mask);
    if ~isempty(idx)
      if any(~isfinite(jam.window_s))
        jam.window_s = [tel.t(idx(1)), tel.t(idx(end))];
      end
    end
  end
end

