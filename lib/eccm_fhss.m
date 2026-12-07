function res = eccm_fhss(tel, cfg)
% ECCM_FHSS  Adaptive FHSS blacklisting, PDR benchmark and jammer classifier.
%
%   RES = ECCM_FHSS(TEL, CFG) consumes one telemetry frame set produced by
%   SYNTH_TELEMETRY (TEL must contain t, channel_index, snr_db, jsr_db and
%   packet_ok) and returns the deterministic Phase-2 ECCM result:
%
%     RES.blacklist_mask       N-by-n_ch logical, enforced blacklist per frame
%     RES.raw_blacklist_mask   blacklist before graceful degradation
%     RES.active_mask          ~blacklist_mask, at least min_active_channels
%     RES.selected_channel     N-by-1 adaptive channel choice per frame
%     RES.snr_est/jsr_est/per_est  N-by-n_ch causal moving-average estimates
%     RES.pdr_fixed/fhss/adaptive  expected PDR; fixed is the worst-channel
%                                  (conservative) fixed-frequency baseline
%     RES.pdr_fixed_configured      PDR of cfg.eccm.fixed_channel specifically
%     RES.snr_eff_fixed/fhss/adaptive  mean effective SNR per receiver
%     RES.pdr_observed         empirical PDR of the observed blind FHSS link
%     RES.jammer_detected      logical
%     RES.jammer_type          'none' | 'barrage' | 'spot' | 'sweep'
%     RES.jamming_confidence   0..1
%     RES.jamming_window_s     [t_start t_end] or [NaN NaN]
%     RES.blacklisted_channels channels ever blacklisted (summary vector)
%
%   The estimator is causal and random-free: each frame updates only the
%   observed channel's moving-average SNR/JSR/PER window, and all receivers
%   are scored on the same estimated channel matrix. See DEFAULT_CFG for the
%   ECCM parameters and TEST_ALL for the acceptance tests.
%
%   See also SYNTH_TELEMETRY, DEFAULT_CFG.

  if (nargin < 1) || isempty(tel)
    error('eccm_fhss:invalidTelemetry', 'TEL must be a telemetry struct.');
  end
  if (nargin < 2) || isempty(cfg)
    cfg = default_cfg();
  end
  validate_inputs(tel, cfg);

  fs = cfg.sim.fs;
  N = numel(tel.t);
  n_ch = cfg.fhss.n_channels;
  fixed_ch = cfg.eccm.fixed_channel;
  min_active = cfg.eccm.min_active_channels;
  win_hops = cfg.eccm.est_window_hops;

  ch_obs = double(tel.channel_index(:));
  snr_obs = double(tel.snr_db(:));
  jsr_obs = double(tel.jsr_db(:));
  ok_obs = logical(tel.packet_ok(:));

  % Per-channel causal moving windows (initialised with the clean prior).
  prior_snr = cfg.radio.baseline_snr_db;
  prior_jsr = cfg.attack.ambient_jsr_db;
  prior_per = model_per(prior_snr, cfg);
  snr_hist = repmat(prior_snr, n_ch, win_hops);
  jsr_hist = repmat(prior_jsr, n_ch, win_hops);
  per_hist = repmat(prior_per, n_ch, win_hops);
  hist_pos = ones(n_ch, 1);

  snr_hat = repmat(prior_snr, n_ch, 1);
  jsr_hat = repmat(prior_jsr, n_ch, 1);
  per_hat = repmat(prior_per, n_ch, 1);
  hold = zeros(n_ch, 1);

  snr_est = zeros(N, n_ch);
  jsr_est = zeros(N, n_ch);
  per_est = zeros(N, n_ch);
  raw_black = false(N, n_ch);
  blacklist = false(N, n_ch);
  active = false(N, n_ch);
  selected = zeros(N, 1);
  per_sel = zeros(N, 3);   % fixed, blind FHSS, adaptive
  snr_sel = zeros(N, 3);

  for k = 1:N
    % Estimates available *before* receiving frame k (strictly causal).
    snr_est(k,:) = snr_hat';
    jsr_est(k,:) = jsr_hat';
    per_est(k,:) = per_hat';

    if k == 1
      active_prev = true(1, n_ch);
    else
      active_prev = active(k-1,:);
    end
    if ~any(active_prev)
      active_prev = true(1, n_ch);       % defensive fallback
    end

    % Adaptive receiver picks the best estimated active channel.
    score = snr_hat;
    score(~active_prev) = -Inf;
    [best, c_adapt] = max(score);
    if ~isfinite(best)
      c_adapt = fixed_ch;
    end
    selected(k) = c_adapt;

    % Fair comparison: all receivers are scored on the same estimate matrix.
    c_blind = ch_obs(k);
    per_sel(k,:) = [per_hat(fixed_ch), per_hat(c_blind), per_hat(c_adapt)];
    snr_sel(k,:) = [snr_hat(fixed_ch), snr_hat(c_blind), snr_hat(c_adapt)];

    % Update the moving window of the channel that actually carried frame k.
    c = c_blind;
    p = hist_pos(c);
    snr_hist(c,p) = snr_obs(k);
    jsr_hist(c,p) = jsr_obs(k);
    per_hist(c,p) = double(~ok_obs(k));
    hist_pos(c) = mod(p, win_hops) + 1;
    snr_hat(c) = mean(snr_hist(c,:));
    jsr_hat(c) = mean(jsr_hist(c,:));
    per_hat(c) = min(max(model_per(snr_hat(c), cfg), ...
                         mean(per_hist(c,:))), cfg.radio.max_per);

    % Threshold-triggered quarantine with a fixed cooldown.
    hold = max(0, hold - 1);
    inst_hit = jsr_obs(k) > cfg.thresholds.jsr_jam_db || ...
               snr_obs(k) < cfg.thresholds.snr_min_db;
    if inst_hit
      hold(c) = cfg.eccm.recovery_hops;
    end
    raw = hold > 0;

    % Graceful degradation: never drop below the minimum active pool.
    enforced = raw;
    if nnz(~enforced) < min_active
      candidates = find(enforced);
      ranked = sortrows([-snr_hat(candidates), jsr_hat(candidates), ...
                         candidates]);
      keep = ranked(1:min_active, 3);
      enforced(keep) = false;
    end

    raw_black(k,:) = raw';
    blacklist(k,:) = enforced';
    active(k,:) = ~enforced';
  end


  res = struct();
  res.t = tel.t(:);
  res.channel_index = ch_obs;
  res.blacklist_mask = blacklist;
  res.raw_blacklist_mask = raw_black;
  res.active_mask = active;
  res.active_count = sum(active, 2);
  res.blacklist_count = sum(blacklist, 2);
  res.max_simultaneous_blacklisted = max(res.blacklist_count);
  res.min_active_observed = min(res.active_count);
  res.selected_channel = selected;
  res.snr_est = snr_est;
  res.jsr_est = jsr_est;
  res.per_est = per_est;

  pdr_by_channel = mean(1 - per_est, 1);
  [res.pdr_fixed, res.fixed_channel_evaluated] = min(pdr_by_channel);
  res.pdr_fixed_configured = mean(1 - per_sel(:,1));
  res.pdr_fhss = mean(1 - per_sel(:,2));
  res.pdr_adaptive = mean(1 - per_sel(:,3));
  res.pdr_observed = mean(ok_obs);
  res.pdr_gain_adaptive_vs_fhss = res.pdr_adaptive - res.pdr_fhss;
  res.snr_eff_fixed = mean(snr_est(:, res.fixed_channel_evaluated));
  res.snr_eff_fixed_configured = mean(snr_sel(:,1));
  res.snr_eff_fhss = mean(snr_sel(:,2));
  res.snr_eff_adaptive = mean(snr_sel(:,3));
  res.pdr = struct('fixed', res.pdr_fixed, 'fhss', res.pdr_fhss, ...
                   'adaptive', res.pdr_adaptive);
  res.snr_eff = struct('fixed', res.snr_eff_fixed, ...
                       'fhss', res.snr_eff_fhss, ...
                       'adaptive', res.snr_eff_adaptive);

  res.blacklisted_channels = find(any(blacklist, 1))';
  res.blacklisted_final = find(blacklist(end, :))';
  res.blacklist_counts = sum(blacklist, 1);

  [res.jammer_detected, res.jammer_type, res.jamming_confidence, ...
   res.jamming_window_s, res.classifier] = ...
      classify_jammer(tel, res, cfg);

  res.meta = struct('config_version', cfg.config_version, ...
                    'generator', 'eccm_fhss', ...
                    'fs', fs, ...
                    'n_channels', n_ch, ...
                    'fixed_channel', fixed_ch, ...
                    'est_window_hops', win_hops, ...
                    'recovery_hops', cfg.eccm.recovery_hops, ...
                    'min_active_channels', min_active);
end


% -------------------------------------------------------------------------
function validate_inputs(tel, cfg)
  if ~isstruct(tel)
    error('eccm_fhss:invalidTelemetry', 'TEL must be a struct.');
  end
  if ~isstruct(cfg) || ~isfield(cfg, 'eccm') || ~isfield(cfg, 'fhss') ...
     || ~isfield(cfg, 'radio') || ~isfield(cfg, 'thresholds') ...
     || ~isfield(cfg, 'attack') || ~isfield(cfg, 'sim')
    error('eccm_fhss:invalidConfig', ...
          'CFG must be a configuration created by DEFAULT_CFG.');
  end
  eccm_fields = {'fixed_channel', 'est_window_hops', 'recovery_hops', ...
                 'min_active_channels', 'classifier_window_s', ...
                 'classifier_min_frames', 'classifier_hit_fraction', ...
                 'classifier_channel_min_ratio', 'barrage_spread_ratio', ...
                 'sweep_stability_max', 'sweep_drift_ch_per_s'};
  for q = 1:numel(eccm_fields)
    if ~isfield(cfg.eccm, eccm_fields{q})
      error('eccm_fhss:invalidConfig', ...
            'CFG.eccm.%s is required.', eccm_fields{q});
    end
  end
  n_ch = cfg.fhss.n_channels;
  if cfg.eccm.fixed_channel < 1 || cfg.eccm.fixed_channel > n_ch || ...
     cfg.eccm.fixed_channel ~= fix(cfg.eccm.fixed_channel) || ...
     cfg.eccm.est_window_hops < 1 || ...
     cfg.eccm.est_window_hops ~= fix(cfg.eccm.est_window_hops) || ...
     cfg.eccm.recovery_hops < 1 || ...
     cfg.eccm.recovery_hops ~= fix(cfg.eccm.recovery_hops) || ...
     cfg.eccm.min_active_channels < 1 || ...
     cfg.eccm.min_active_channels > n_ch || ...
     cfg.eccm.min_active_channels ~= fix(cfg.eccm.min_active_channels)
    error('eccm_fhss:invalidConfig', ...
          'CFG.eccm channel/window settings are out of range.');
  end

  required = {'t', 'channel_index', 'snr_db', 'jsr_db', 'packet_ok'};
  if ~isfield(tel, 't')
    error('eccm_fhss:invalidTelemetry', 'TEL.t is required.');
  end
  N = numel(tel.t);
  if N < 2
    error('eccm_fhss:invalidTelemetry', ...
          'TEL must contain at least two frames.');
  end
  for q = 1:numel(required)
    name = required{q};
    if ~isfield(tel, name)
      error('eccm_fhss:invalidTelemetry', 'TEL.%s is required.', name);
    end
    if numel(tel.(name)) ~= N
      error('eccm_fhss:invalidTelemetry', ...
            'TEL.%s must have one value per frame.', name);
    end
  end
  if any(~isfinite(tel.t(:))) || any(~isfinite(tel.snr_db(:))) ...
     || any(~isfinite(tel.jsr_db(:)))
    error('eccm_fhss:invalidTelemetry', ...
          'TEL time, SNR and JSR values must be finite.');
  end
  ch = tel.channel_index(:);
  if any(~isfinite(ch)) || any(ch ~= fix(ch)) || ...
     any(ch < 1) || any(ch > cfg.fhss.n_channels)
    error('eccm_fhss:invalidTelemetry', ...
          'TEL.channel_index must contain integers in [1, n_channels].');
  end
end

% -------------------------------------------------------------------------
function p = model_per(snr_db, cfg)
  p = 1 ./ (1 + exp((snr_db - cfg.radio.snr_threshold_db) / ...
                    cfg.radio.per_slope_db));
  p = min(max(p, 0), cfg.radio.max_per);
end


% -------------------------------------------------------------------------
function [detected, jtype, confidence, window_s, feat] = ...
    classify_jammer(tel, res, cfg)
  N = numel(tel.t);
  n_ch = cfg.fhss.n_channels;
  fs = cfg.sim.fs;

  % Fast time-frequency hit matrix: the raw (pre-graceful) quarantine mask
  % retains each instantaneous JSR/SNR violation for recovery_hops frames.
  hit = logical(res.raw_blacklist_mask);
  % Detection uses "any channel hit"; spectral spread is measured separately.
  frame_hit = double(any(hit, 2));
  win = max(1, round(cfg.eccm.classifier_window_s * fs));
  smooth = filter(ones(win, 1) / win, 1, frame_hit);
  active = smooth > cfg.eccm.classifier_hit_fraction;
  n_active = nnz(active);

  feat = struct('spread_ratio', 0, 'union_ratio', 0, ...
                'temporal_correlation', 0, 'stability', 0, ...
                'center_drift_ch_per_s', 0, 'center_mean_ch', NaN, ...
                'center_std_ch', 0, 'active_frames', n_active, ...
                'smoothed_peak', max(smooth), ...
                'class_scores', struct('barrage', 0, 'spot', 0, 'sweep', 0));

  if n_active < cfg.eccm.classifier_min_frames
    detected = false;
    jtype = 'none';
    confidence = 0;
    window_s = [NaN NaN];
    return;
  end

  idx = find(active);
  H = hit(idx, :);

  % Spectral spread = average fraction of channels affected per frame.
  spread = mean(mean(H, 2));
  union_hit = any(H, 1);
  union_ratio = mean(union_hit);

  % Time-frequency correlation on the channels that registered hits.
  counts = mean(H, 1);
  chans = find(counts >= cfg.eccm.classifier_channel_min_ratio);
  temporal_corr = 0;
  if numel(chans) >= 2
    X = H(:, chans);
    X = bsxfun(@minus, X, mean(X, 1));
    nrm = sqrt(sum(X.^2, 1));
    valid = nrm > 0;
    X = X(:, valid);
    nrm = nrm(valid);
    if size(X, 2) >= 2
      C = (X' * X) ./ (nrm' * nrm);
      off_diag = ~eye(size(C));
      temporal_corr = mean(C(off_diag));
    end
  end

  % Stability of the per-frame affected set relative to its union.
  if any(union_hit)
    inter = sum(bsxfun(@and, H, union_hit), 2);
    uni = sum(bsxfun(@or, H, union_hit), 2);
    stability = mean(inter ./ max(uni, 1));
  else
    stability = 0;
  end

  % JSR-weighted centre frequency and its mean absolute drift rate.
  w = max(res.jsr_est(idx,:) - cfg.thresholds.jsr_warn_db, 0);
  wsum = sum(w, 2);
  valid = wsum > 0;
  center = NaN(numel(idx), 1);
  if any(valid)
    center(valid) = sum(bsxfun(@times, w(valid,:), 1:n_ch), 2) ./ ...
                    wsum(valid);
  end
  drift = 0;
  center_mean = NaN;
  center_std = 0;
  if nnz(valid) >= 2
    cc = center(valid);
    d = diff(cc);
    if ~isempty(d)
      drift = mean(abs(d)) * fs;
    end
    center_mean = mean(cc);
    center_std = std(cc);
  end

  % Deterministic rule-based classifier.
  thr = cfg.eccm;
  scores = [logistic((spread - thr.barrage_spread_ratio) / 0.05), ...
            logistic((thr.barrage_spread_ratio - spread) / 0.05) * ...
            logistic((temporal_corr - 0.4) / 0.1) * ...
            logistic((thr.sweep_drift_ch_per_s - drift) / 0.5), ...
            max(logistic((drift - thr.sweep_drift_ch_per_s) / 0.5), ...
                logistic((thr.sweep_stability_max - stability) / 0.1))];
  scores = max(scores, 0);
  total = sum(scores);
  if total <= 0
    scores = ones(1, 3) / 3;
  else
    scores = scores / total;
  end

  if spread > thr.barrage_spread_ratio
    jtype = 'barrage';
    ci = 1;
  elseif (drift > thr.sweep_drift_ch_per_s) || ...
         (stability < thr.sweep_stability_max)
    jtype = 'sweep';
    ci = 3;
  else
    jtype = 'spot';
    ci = 2;
  end

  evidence = min(1, n_active / max(1, thr.classifier_min_frames)) * ...
             min(1, max(smooth));
  confidence = max(0, min(1, evidence * scores(ci)));

  detected = true;
  window_s = [tel.t(idx(1)), tel.t(idx(end))];

  feat.spread_ratio = spread;
  feat.union_ratio = union_ratio;
  feat.temporal_correlation = temporal_corr;
  feat.stability = stability;
  feat.center_drift_ch_per_s = drift;
  feat.center_mean_ch = center_mean;
  feat.center_std_ch = center_std;
  feat.active_frames = n_active;
  feat.smoothed_peak = max(smooth);
  feat.class_scores = struct('barrage', scores(1), 'spot', scores(2), ...
                             'sweep', scores(3));
end

% -------------------------------------------------------------------------
function y = logistic(x)
  x = max(min(x, 50), -50);
  y = 1 ./ (1 + exp(-x));
end

