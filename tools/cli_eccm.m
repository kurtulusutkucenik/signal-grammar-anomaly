#!/usr/bin/env -S octave -qf
function varargout = cli_eccm(varargin)
% CLI_ECCM  JSONL telemetry bridge, detector CLI and headless demo report.
%
%   CLI_ECCM('simulate', '--scenario', NAME, '--seed', SEED, '--out', PATH)
%       Generate one deterministic SYNTH_TELEMETRY scenario, run ECCM_FHSS
%       and GRAMMAR_DETECTOR, and export one JSONL frame per telemetry step.
%
%   CLI_ECCM('detect', '--input', PATH, '--out', PATH, '--plot', PNG)
%       Read simulator or live-node JSONL telemetry, run the Phase-2 ECCM
%       and Phase-3 grammar engines, write a schema-versioned summary/event
%       JSONL report and optionally render a four-panel PNG.
%
%   CLI_ECCM('verify', '--seed', SEED, '--out', PATH)
%       Run all six scenarios end to end through JSONL, check the expected
%       jammer/spoofing/replay detections and write one summary per scenario.
%       Any failed expectation raises cli_eccm:verifyFailed (non-zero exit
%       when the file is executed directly).
%
%   CLI_ECCM('stream', '--scenario', NAME, '--seed', SEED)
%       Print exactly one signal-grammar.telemetry/1.0 JSONL record to stdout
%       for an autonomous agent (ASLAN OS / Linux-Log-Guardian).
%
%   CLI_ECCM('demo', '--seed', SEED, '--out-dir', DIR, '--plot', PNG)
%       Build a mixed ECCM+spoofing showcase: sample JSONL simulations and
%       reports under DIR plus a four-panel PNG (default docs/images).
%
%   Supported flags: --scenario, --seed, --out, --input, --plot, --out-dir.
%
%   JSONL schema (all lines):
%     {"schema":"signal-grammar.telemetry/1.0", ...}
%
%   Frame records (simulate) accept the canonical flat keys plus the
%   ESP32/NRF24L01/ACS712/Hall aliases used by real serial logs:
%     t_s, packet_time_s, cmd_voltage_v, current_a / acs712_current_a,
%     rpm / hall_rpm, position_m / gnss_position_m, altitude_m,
%     channel_index / channel, hopped_freq_hz, snr_db, jsr_db, packet_ok.
%   Nested "sensors" and "rf" objects are emitted as well, so the same file
%   can be produced by synth_telemetry or by the hardware firmware.
%
%   See also SYNTH_TELEMETRY, ECCM_FHSS, GRAMMAR_DETECTOR,
%   RENDER_ECCM_REPORT, CONFIGURE_HEADLESS_GRAPHICS.

  root = fileparts(fileparts(mfilename('fullpath')));
  addpath(fullfile(root, 'config'));
  addpath(fullfile(root, 'lib'));

  if nargin == 0
    print_usage();
    if nargout > 0
      varargout{1} = struct('usage', true);
    end
    return;
  end

  command = lower(strtrim(char(varargin{1})));
  opts = parse_options(varargin(2:end));

  switch command
    case 'simulate'
      result = do_simulate(opts, root);
    case 'detect'
      result = do_detect(opts, root);
    case 'verify'
      result = do_verify(opts, root);
    case 'stream'
      result = do_stream(opts, root);
    case 'demo'
      result = do_demo(opts, root);
    case {'help', '--help', '-h'}
      print_usage();
      result = struct('usage', true);
    otherwise
      error('cli_eccm:unknownCommand', ...
            'Unknown command "%s". Expected simulate, detect, verify, stream, demo or help.', ...
            command);
  end

  if nargout > 0
    varargout{1} = result;
  end
end

% -------------------------------------------------------------------------
function opts = parse_options(args)
  opts = struct('scenario', '', 'seed', [], 'out', '', ...
                'input', '', 'plot', '', 'out_dir', '');
  k = 1;
  while k <= numel(args)
    token = char(args{k});
    switch token
      case {'--scenario', '--seed', '--out', '--input', '--plot', '--out-dir'}
        if k == numel(args)
          error('cli_eccm:invalidArgument', ...
                'Option %s requires a value.', token);
        end
        value = char(args{k+1});
        switch token
          case '--scenario'
            opts.scenario = lower(strtrim(value));
          case '--seed'
            opts.seed = parse_seed(value);
          case '--out'
            opts.out = value;
          case '--input'
            opts.input = value;
          case '--plot'
            opts.plot = value;
          case '--out-dir'
            opts.out_dir = value;
        end
        k = k + 2;
      case {'--help', '-h'}
        print_usage();
        opts.help = true;
        k = k + 1;
      otherwise
        error('cli_eccm:invalidArgument', ...
              'Unknown option "%s".', token);
    end
  end
end

% -------------------------------------------------------------------------
function seed = parse_seed(value)
  seed = str2double(value);
  if ~isscalar(seed) || ~isfinite(seed) || seed < 0 || seed ~= fix(seed)
    error('cli_eccm:invalidSeed', ...
          'SEED must be a non-negative integer, got "%s".', value);
  end
  seed = double(seed);
end

% -------------------------------------------------------------------------
function cfg = make_cfg(seed)
  if isempty(seed)
    cfg = default_cfg();
  else
    cfg = default_cfg(struct('sim', struct('seed', seed)));
  end
end

% -------------------------------------------------------------------------
function scenario = choose_scenario(opts, cfg, fallback)
  if isempty(opts.scenario)
    scenario = fallback;
  else
    scenario = opts.scenario;
  end
  if ~any(strcmp(scenario, cfg.scenarios))
    error('cli_eccm:unknownScenario', ...
          'Unknown scenario "%s". Valid scenarios: %s', ...
          scenario, strjoin(cfg.scenarios, ', '));
  end
end

% -------------------------------------------------------------------------
function print_usage()
  fprintf(['Usage:\n' ...
    '  octave -qf tools/cli_eccm.m simulate --scenario NAME --seed N --out FILE.jsonl\n' ...
    '  octave -qf tools/cli_eccm.m detect --input FILE.jsonl --out REPORT.jsonl [--plot FILE.png]\n' ...
    '  octave -qf tools/cli_eccm.m verify --seed N --out RESULTS.jsonl\n' ...
    '  octave -qf tools/cli_eccm.m stream --scenario NAME --seed N\n' ...
    '  octave -qf tools/cli_eccm.m demo --seed N [--out-dir DIR] [--plot FILE.png]\n']);
end

% -------------------------------------------------------------------------
function result = do_simulate(opts, root)
  cfg = make_cfg(opts.seed);
  scenario = choose_scenario(opts, cfg, 'nominal');
  seed = cfg.sim.seed;
  if isempty(opts.out)
    opts.out = fullfile(root, 'results', ...
                        sprintf('simulation_%s_seed%d.jsonl', scenario, seed));
  end
  ensure_parent(opts.out);

  [tm, truth] = synth_telemetry(cfg, scenario, seed);
  eccm = eccm_fhss(tm, cfg);
  grammar = grammar_detector(tm, cfg, eccm);
  write_frame_jsonl(opts.out, tm, scenario, seed, cfg);

  result = struct('command', 'simulate', 'scenario', scenario, ...
                  'seed', seed, 'out', opts.out, 'n_frames', numel(tm.t), ...
                  'telemetry', tm, 'truth', truth, 'eccm', eccm, ...
                  'grammar', grammar, 'cfg', cfg);
  fprintf('simulate: %d frames -> %s\n', numel(tm.t), opts.out);
end

% -------------------------------------------------------------------------
function write_frame_jsonl(path, tm, scenario, seed, cfg)
% Export one hardware-compatible telemetry object per line.
  fid = open_output(path);
  cleanup = onCleanup(@() fclose(fid)); %#ok<NASGU>
  N = numel(tm.t);
  for k = 1:N
    pos = tm.position_m(k, :);
    rec = struct();
    rec.schema = schema_version();
    rec.record_type = 'telemetry';
    rec.source = 'esp32-nrf24l01-acs712-hall';
    rec.scenario = scenario;
    rec.seed = double(seed);
    rec.frame_id = double(tm.frame_id(k));
    rec.t_s = double(tm.t(k));
    rec.packet_time_s = double(tm.packet_time(k));
    rec.timestamp_us = round(double(tm.t(k))*1e6);
    rec.cmd_voltage_v = double(tm.cmd_voltage_v(k));
    rec.current_a = double(tm.current_a(k));
    rec.rpm = double(tm.rpm(k));
    rec.position_m = double(pos(:)');
    rec.altitude_m = double(tm.altitude_m(k));
    rec.channel_index = double(tm.channel_index(k));
    rec.hopped_freq_hz = double(tm.hopped_freq_hz(k));
    rec.snr_db = double(tm.snr_db(k));
    rec.jsr_db = double(tm.jsr_db(k));
    rec.packet_ok = logical(tm.packet_ok(k));
    rec.sensors = struct( ...
        'acs712_current_a', double(tm.current_a(k)), ...
        'hall_rpm', double(tm.rpm(k)), ...
        'gnss_position_m', double(pos(:)'), ...
        'altitude_m', double(tm.altitude_m(k)));
    rec.rf = struct( ...
        'channel_index', double(tm.channel_index(k)), ...
        'hopped_freq_hz', double(tm.hopped_freq_hz(k)), ...
        'snr_db', double(tm.snr_db(k)), ...
        'jsr_db', double(tm.jsr_db(k)), ...
        'packet_ok', logical(tm.packet_ok(k)), ...
        'payload_bytes', cfg.radio.packet_payload_bytes);
    rec.meta = struct( ...
        'fs_hz', cfg.sim.fs, ...
        'hop_rate_hz', cfg.fhss.hop_rate_hz, ...
        'n_channels', cfg.fhss.n_channels, ...
        'config_version', cfg.config_version, ...
        'generator', 'synth_telemetry');
    fprintf(fid, '%s\n', jsonencode(rec));
  end
end

% -------------------------------------------------------------------------
function result = do_detect(opts, root)
  if isempty(opts.input)
    error('cli_eccm:missingInput', ...
          'detect requires --input <telemetry.jsonl>.');
  end
  if exist(opts.input, 'file') ~= 2
    error('cli_eccm:missingInput', ...
          'Input JSONL file not found: %s', opts.input);
  end
  if isempty(opts.out)
    opts.out = fullfile(root, 'results', 'eccm_report.jsonl');
  end
  ensure_parent(opts.out);

  cfg = default_cfg();
  [tm, parse_info] = read_frame_jsonl(opts.input, cfg);
  % A live node may advertise a different frame/hop rate in its metadata;
  % keep the one-hop-per-frame invariant before invoking the causal engines.
  if isfield(tm.meta, 'fs') && isfinite(tm.meta.fs) && ...
     tm.meta.fs > 0 && abs(tm.meta.fs - cfg.sim.fs) > 1e-9
    cfg = default_cfg(struct('sim', struct('fs', tm.meta.fs), ...
                            'fhss', struct('hop_rate_hz', tm.meta.fs)));
  end
  eccm = eccm_fhss(tm, cfg);
  grammar = grammar_detector(tm, cfg, eccm);

  scenario = 'external';
  seed = cfg.sim.seed;
  if isfield(tm.meta, 'scenario') && ~isempty(tm.meta.scenario)
    scenario = tm.meta.scenario;
  end
  if isfield(tm.meta, 'seed') && ~isempty(tm.meta.seed)
    seed = tm.meta.seed;
  end

  records = {build_summary('cli_eccm.detect', 'summary', scenario, seed, ...
                           tm, eccm, grammar)};
  records = append_event_records(records, 'cli_eccm.detect', scenario, ...
                                 seed, eccm, grammar);
  write_jsonl_records(opts.out, records);

  if ~isempty(opts.plot)
    report = struct('cfg', cfg, 'telemetry', tm, 'eccm_telemetry', tm, ...
                    'eccm', eccm, 'grammar', grammar);
    render_eccm_report(report, opts.plot);
  end

  result = struct('command', 'detect', 'input', opts.input, ...
                  'out', opts.out, 'n_frames', numel(tm.t), ...
                  'n_skipped', parse_info.skipped, ...
                  'telemetry', tm, 'eccm', eccm, 'grammar', grammar, ...
                  'cfg', cfg);
  fprintf('detect: %d frames -> %s (skipped %d non-frame lines)\n', ...
          numel(tm.t), opts.out, parse_info.skipped);
end

% -------------------------------------------------------------------------
function [tm, info] = read_frame_jsonl(path, cfg)
% Read simulator output or a live ESP32/NRF24L01 serial JSONL capture.
% Unknown/blank lines (boot messages, report summaries) are skipped.
  fid = fopen(path, 'r');
  if fid < 0
    error('cli_eccm:ioError', 'Could not open input JSONL: %s', path);
  end
  cleanup = onCleanup(@() fclose(fid)); %#ok<NASGU>

  rows = {};
  skipped = 0;
  line_no = 0;
  while true
    line = fgetl(fid);
    if ~ischar(line)
      break;
    end
    line_no = line_no + 1;
    line = strtrim(line);
    if isempty(line) || line(1) == '#' || line(1) ~= '{'
      skipped = skipped + 1;
      continue;
    end
    try
      rec = jsondecode(line);
    catch
      skipped = skipped + 1;
      continue;
    end
    if ~isstruct(rec)
      skipped = skipped + 1;
      continue;
    end
    if isfield(rec, 'record_type') && ...
       ~any(strcmpi(char(rec.record_type), {'telemetry', 'frame', 'sample'}))
      skipped = skipped + 1;
      continue;
    end
    rows{end+1} = rec; %#ok<AGROW>
  end
  if isempty(rows)
    error('cli_eccm:invalidJsonl', ...
          'No telemetry frame records found in %s (%d skipped lines).', ...
          path, skipped);
  end

  N = numel(rows);
  t = nan(N, 1);
  packet_time = nan(N, 1);
  frame_id = (1:N)';
  cmd_voltage = nan(N, 1);
  current = nan(N, 1);
  rpm = nan(N, 1);
  position = nan(N, 3);
  altitude = nan(N, 1);
  channel = nan(N, 1);
  freq = nan(N, 1);
  snr = nan(N, 1);
  jsr = nan(N, 1);
  packet_ok = true(N, 1);

  scenario = '';
  seed = [];
  config_version = cfg.config_version;
  fs_meta = cfg.sim.fs;

  for k = 1:N
    rec = rows{k};

    [t(k), found_t] = pick_first(rec, {'t_s', 't', 'time_s', 'timestamp_s'});
    if ~found_t
      [t_us, found_us] = pick_first(rec, {'timestamp_us', 't_us'});
      if found_us
        t(k) = t_us / 1e6;
      else
        [t_ms, found_ms] = pick_first(rec, {'timestamp_ms', 't_ms'});
        if found_ms
          t(k) = t_ms / 1e3;
        end
      end
    end

    [packet_time(k), found_pt] = pick_first(rec, ...
        {'packet_time_s', 'packet_time', 'rx_timestamp_s', 'rx_time_s'});
    if ~found_pt || ~isfinite(packet_time(k))
      packet_time(k) = t(k);
    end

    [frame_id(k), found_id] = pick_first(rec, {'frame_id', 'frame', 'seq'});
    if ~found_id || ~isfinite(frame_id(k))
      frame_id(k) = k;
    end

    [cmd_voltage(k), found_v] = pick_first(rec, ...
        {'cmd_voltage_v', 'esc_cmd_voltage_v', 'actuator.cmd_voltage_v'});
    if ~found_v
      error('cli_eccm:invalidJsonl', ...
            'Frame %d has no cmd_voltage_v/esc_cmd_voltage_v field.', k);
    end

    [current(k), found_i] = pick_first(rec, ...
        {'current_a', 'acs712_current_a', 'sensor.current_a', ...
         'sensor.acs712_current_a'});
    if ~found_i
      error('cli_eccm:invalidJsonl', ...
            'Frame %d has no current_a/acs712_current_a field.', k);
    end

    [rpm(k), found_rpm] = pick_first(rec, ...
        {'rpm', 'hall_rpm', 'motor_rpm', 'sensor.rpm', 'sensor.hall_rpm'});
    if ~found_rpm
      error('cli_eccm:invalidJsonl', ...
            'Frame %d has no rpm/hall_rpm field.', k);
    end

    [pos, found_pos] = pick_first(rec, ...
        {'position_m', 'gnss_position_m', 'sensor.gnss_position_m', ...
         'gnss.position_m'});
    found_alt3 = false;
    if ~found_pos
      [alt_only, found_alt3] = pick_first(rec, ...
          {'altitude_m', 'sensor.altitude_m', 'gnss.altitude_m'});
      if found_alt3
        pos = [0, 0, alt_only];
      end
    end
    if found_pos || found_alt3
      pos = double(pos(:)');
      if numel(pos) ~= 3 || any(~isfinite(pos))
        error('cli_eccm:invalidJsonl', ...
              'Frame %d position must be a finite 3-vector.', k);
      end
      position(k, :) = pos;
    else
      error('cli_eccm:invalidJsonl', ...
            'Frame %d has no position_m/gnss_position_m field.', k);
    end

    [altitude(k), found_alt2] = pick_first(rec, ...
        {'altitude_m', 'sensor.altitude_m', 'gnss.altitude_m'});
    if ~found_alt2 || ~isfinite(altitude(k))
      altitude(k) = position(k, 3);
    end

    [channel(k), found_ch] = pick_first(rec, ...
        {'channel_index', 'channel', 'rf.channel_index', 'rf.channel'});
    if ~found_ch
      error('cli_eccm:invalidJsonl', ...
            'Frame %d has no channel_index/channel field.', k);
    end

    [freq(k), found_f] = pick_first(rec, ...
        {'hopped_freq_hz', 'rf.hopped_freq_hz', 'freq_hz'});
    if ~found_f || ~isfinite(freq(k))
      freq(k) = cfg.fhss.base_freq_hz + ...
                (channel(k) - 1)*cfg.fhss.channel_spacing_hz;
    end

    [snr(k), found_snr] = pick_first(rec, ...
        {'snr_db', 'rf.snr_db', 'link.snr_db'});
    if ~found_snr || ~isfinite(snr(k))
      snr(k) = cfg.radio.baseline_snr_db;
    end

    [jsr(k), found_jsr] = pick_first(rec, ...
        {'jsr_db', 'rf.jsr_db', 'link.jsr_db'});
    if ~found_jsr || ~isfinite(jsr(k))
      jsr(k) = cfg.attack.ambient_jsr_db;
    end

    [ok_value, found_ok] = pick_first(rec, ...
        {'packet_ok', 'crc_ok', 'rf.packet_ok', 'rf.crc_ok', ...
         'radio.packet_ok'});
    if found_ok
      packet_ok(k) = to_logical(ok_value);
    end

    if isempty(scenario)
      [scenario, found_sc] = pick_first(rec, {'scenario', 'meta.scenario'});
      if ~found_sc
        scenario = '';
      end
    end
    if isempty(seed)
      [seed, found_seed] = pick_first(rec, {'seed', 'meta.seed'});
      if found_seed && (~isscalar(seed) || ~isfinite(seed) || ...
                        seed < 0 || seed ~= fix(seed))
        seed = [];
      end
    end
    [cv, found_cv] = pick_first(rec, {'meta.config_version', 'config_version'});
    if found_cv && ischar(cv)
      config_version = cv;
    end
    [fs_tmp, found_fs] = pick_first(rec, {'meta.fs_hz', 'fs_hz', 'fs'});
    if found_fs && isscalar(fs_tmp) && isfinite(fs_tmp) && fs_tmp > 0
      fs_meta = double(fs_tmp);
    end
  end

  % Fill/validate required fields and build the SYNTH_TELEMETRY contract.
  required = {t, packet_time, cmd_voltage, current, rpm, altitude, ...
              position, channel, snr, jsr};
  names = {'t_s', 'packet_time_s', 'cmd_voltage_v', 'current_a', ...
           'rpm', 'altitude_m', 'position_m', 'channel_index', ...
           'snr_db', 'jsr_db'};
  for q = 1:numel(required)
    if any(~isfinite(required{q}(:)))
      error('cli_eccm:invalidJsonl', ...
            'Field %s contains missing/non-finite values.', names{q});
    end
  end
  if any(diff(t) <= 0)
    error('cli_eccm:nonMonotonicTime', ...
          'Frame t_s values must be strictly increasing.');
  end
  if any(channel ~= fix(channel)) || any(channel < 1) || ...
     any(channel > cfg.fhss.n_channels)
    error('cli_eccm:invalidJsonl', ...
          'channel_index values must be integers in [1, %d].', ...
          cfg.fhss.n_channels);
  end
  if any(current < 0) || any(rpm < 0)
    error('cli_eccm:invalidJsonl', ...
          'current_a and rpm must be non-negative.');
  end
  if any(packet_ok ~= 0 & packet_ok ~= 1)
    error('cli_eccm:invalidJsonl', ...
          'packet_ok values must be boolean/binary.');
  end

  tm = struct();
  tm.t = t;
  tm.packet_time = packet_time;
  tm.frame_id = frame_id;
  tm.cmd_voltage_v = cmd_voltage;
  tm.current_a = current;
  tm.rpm = rpm;
  tm.position_m = position;
  tm.altitude_m = altitude;
  tm.channel_index = channel;
  tm.hopped_freq_hz = freq;
  tm.snr_db = snr;
  tm.jsr_db = jsr;
  tm.packet_ok = logical(packet_ok);
  tm.meta = struct('scenario', scenario, 'fs', fs_meta, ...
                   'n_channels', cfg.fhss.n_channels, ...
                   'hop_rate_hz', cfg.fhss.hop_rate_hz, ...
                   'config_version', config_version, ...
                   'generator', 'cli_eccm.read_frame_jsonl');
  if ~isempty(seed)
    tm.meta.seed = double(seed);
  end
  info = struct('skipped', skipped, 'lines', line_no, 'frames', N);
end

% -------------------------------------------------------------------------
function [value, found] = pick_first(rec, paths)
% Return the first non-empty field at one of the dotted paths.
  value = [];
  found = false;
  for k = 1:numel(paths)
    [candidate, exists] = get_path(rec, paths{k});
    if ~exists || isempty(candidate)
      continue;
    end
    value = candidate;
    found = true;
    return;
  end
end

% -------------------------------------------------------------------------
function [value, found] = get_path(rec, path)
  parts = strsplit(path, '.');
  value = rec;
  found = true;
  for k = 1:numel(parts)
    if ~isstruct(value) || ~isfield(value, parts{k})
      value = [];
      found = false;
      return;
    end
    value = value.(parts{k});
  end
end

% -------------------------------------------------------------------------
function value = to_logical(raw)
  if ischar(raw)
    value = any(strcmpi(strtrim(raw), {'true', '1', 'yes', 'ok'}));
  else
    value = logical(raw);
  end
end

% -------------------------------------------------------------------------
function rec = build_summary(source, record_type, scenario, seed, tm, ...
                             eccm, grammar)
% Common signal-grammar.telemetry/1.0 summary/stream record.
  rec = struct();
  rec.schema = schema_version();
  rec.record_type = record_type;
  rec.source = source;
  rec.generated_at = datestr(now, 'yyyy-mm-ddTHH:MM:SS');
  rec.scenario = char(scenario);
  rec.seed = finite_or(seed, 0);
  rec.n_frames = numel(tm.t);
  rec.fs_hz = finite_or(tm.meta.fs, 0);
  rec.duration_s = finite_or(tm.t(end) - tm.t(1), 0);
  rec.status = detection_status(eccm, grammar);
  rec.detections = struct();
  rec.detections.jamming = struct( ...
      'detected', logical(eccm.jammer_detected), ...
      'type', char(eccm.jammer_type), ...
      'confidence', finite_or(eccm.jamming_confidence, 0), ...
      'window_s', window_json(eccm.jamming_window_s));
  rec.detections.attack = struct( ...
      'detected', logical(grammar.attack_detected), ...
      'type', char(grammar.attack_type), ...
      'confidence', finite_or(grammar.confidence, 0), ...
      'window_s', window_json(grammar.anomaly_window_s));
  rec.metrics = struct( ...
      'pdr_fixed', finite_or(eccm.pdr_fixed, 0), ...
      'pdr_fhss', finite_or(eccm.pdr_fhss, 0), ...
      'pdr_adaptive', finite_or(eccm.pdr_adaptive, 0), ...
      'snr_eff_fixed', finite_or(eccm.snr_eff_fixed, 0), ...
      'snr_eff_fhss', finite_or(eccm.snr_eff_fhss, 0), ...
      'snr_eff_adaptive', finite_or(eccm.snr_eff_adaptive, 0));
  rec.evidence = struct( ...
      'blacklisted_channels', row_json(eccm.blacklisted_channels), ...
      'active_channels_min', finite_or(eccm.min_active_observed, 0), ...
      'timestamp_violations', ...
          finite_or(grammar.replay_evidence.timestamp_count, 0), ...
      'duplicate_timestamps', ...
          finite_or(grammar.replay_evidence.duplicate_count, 0), ...
      'stale_fraction', ...
          finite_or(grammar.replay_evidence.stale_fraction, 0), ...
      'physical_event_fraction', ...
          finite_or(grammar.spoof_evidence.physical_fraction, 0));
end

% -------------------------------------------------------------------------
function records = append_event_records(records, source, scenario, seed, ...
                                        eccm, grammar)
  if logical(eccm.jammer_detected)
    records{end+1} = event_record(source, scenario, seed, ...
        sprintf('jamming_%s', char(eccm.jammer_type)), ...
        eccm.jamming_window_s, eccm.jamming_confidence, 'eccm_fhss');
  end
  if logical(grammar.attack_detected)
    records{end+1} = event_record(source, scenario, seed, ...
        char(grammar.attack_type), grammar.anomaly_window_s, ...
        grammar.confidence, 'grammar_detector');
  end
end

% -------------------------------------------------------------------------
function rec = event_record(source, scenario, seed, event_type, window, ...
                            confidence, detector)
  rec = struct();
  rec.schema = schema_version();
  rec.record_type = 'event';
  rec.source = source;
  rec.generated_at = datestr(now, 'yyyy-mm-ddTHH:MM:SS');
  rec.scenario = char(scenario);
  rec.seed = finite_or(seed, 0);
  rec.event_type = char(event_type);
  rec.start_s = finite_or(window(1), 0);
  rec.end_s = finite_or(window(2), 0);
  rec.confidence = finite_or(confidence, 0);
  rec.detector = detector;
  if any(~isfinite(window))
    rec.start_s = 0;
    rec.end_s = 0;
  end
end

% -------------------------------------------------------------------------
function status = detection_status(eccm, grammar)
  if logical(grammar.attack_detected)
    status = 'attack';
  elseif logical(eccm.jammer_detected)
    status = 'jamming';
  else
    status = 'nominal';
  end
end

% -------------------------------------------------------------------------
function value = schema_version()
  value = 'signal-grammar.telemetry/1.0';
end

% -------------------------------------------------------------------------
function result = do_verify(opts, root)
  cfg = make_cfg(opts.seed);
  seed = cfg.sim.seed;
  if isempty(opts.out)
    opts.out = fullfile(root, 'results', 'verify_summary.jsonl');
  end
  ensure_parent(opts.out);

  records = {};
  failures = {};
  all_passed = true;
  fprintf('verify: seed=%d, %d scenarios\n', seed, numel(cfg.scenarios));

  % Pre-generate the expected scenario set in a stable order.
  for k = 1:numel(cfg.scenarios)
    scenario = cfg.scenarios{k};
    [tm_gen, truth] = synth_telemetry(cfg, scenario, seed);

    % Exercise the same JSONL bridge used by simulate/detect for every
    % scenario, then run both engines on the parsed telemetry. This catches
    % schema or serialization regressions, not just engine regressions.
    frame_path = fullfile(tempdir, ...
        sprintf('cli_eccm_verify_%s_%d.jsonl', scenario, seed));
    write_frame_jsonl(frame_path, tm_gen, scenario, seed, cfg);
    [tm, parse_info] = read_frame_jsonl(frame_path, cfg);
    delete(frame_path);
    if parse_info.frames ~= numel(tm_gen.t)
      error('cli_eccm:verifyFailed', ...
            'JSONL roundtrip changed the frame count for %s.', scenario);
    end

    eccm = eccm_fhss(tm, cfg);
    grammar = grammar_detector(tm, cfg, eccm);
    [checks, expected] = verify_expectations(scenario, truth, eccm, grammar);
    checks.jsonl_roundtrip = parse_info.skipped == 0;
    passed = all_checks(checks);
    all_passed = all_passed && passed;

    rec = build_summary('cli_eccm.verify', 'summary', scenario, seed, ...
                        tm, eccm, grammar);
    rec.verification = struct();
    rec.verification.expected = expected;
    rec.verification.observed = struct( ...
        'jammer_detected', logical(eccm.jammer_detected), ...
        'jammer_type', char(eccm.jammer_type), ...
        'attack_detected', logical(grammar.attack_detected), ...
        'attack_type', char(grammar.attack_type), ...
        'jamming_window_s', window_json(eccm.jamming_window_s), ...
        'anomaly_window_s', window_json(grammar.anomaly_window_s));
    rec.verification.checks = checks;
    rec.verification.passed = logical(passed);
    records{end+1} = rec; %#ok<AGROW>

    fprintf('  [%s] %-20s jam=%-8s attack=%-18s\n', ...
            ternary(passed, 'PASS', 'FAIL'), scenario, ...
            char(eccm.jammer_type), char(grammar.attack_type));
    if ~passed
      failures{end+1} = scenario; %#ok<AGROW>
    end
  end

  write_jsonl_records(opts.out, records);
  result = struct('command', 'verify', 'seed', seed, 'out', opts.out, ...
                  'passed', all_passed, 'failures', {failures}, ...
                  'records', {records}, 'cfg', cfg);
  if ~all_passed
    error('cli_eccm:verifyFailed', ...
          'Verification failed for: %s', strjoin(failures, ', '));
  end
  fprintf('verify: all %d scenarios passed -> %s\n', numel(records), opts.out);
end

% -------------------------------------------------------------------------
function [checks, expected] = verify_expectations(scenario, truth, eccm, grammar)
% The six acceptance rules are intentionally strict on type and status.
  checks = struct();
  expected = struct();
  switch scenario
    case 'nominal'
      expected.jammer_detected = false;
      expected.attack_type = 'none';
      checks.jammer_absent = ~logical(eccm.jammer_detected);
      checks.attack_absent = ~logical(grammar.attack_detected);
    case 'barrage_jamming'
      expected.jammer_detected = true;
      expected.jammer_type = 'barrage';
      expected.attack_type = 'none';
      checks.jammer_detected = logical(eccm.jammer_detected);
      checks.jammer_type = strcmp(eccm.jammer_type, 'barrage');
      checks.no_spoof_or_replay = ~logical(grammar.attack_detected);
    case 'spot_jamming'
      expected.jammer_detected = true;
      expected.jammer_type = 'spot';
      expected.attack_type = 'none';
      checks.jammer_detected = logical(eccm.jammer_detected);
      checks.jammer_type = strcmp(eccm.jammer_type, 'spot');
      checks.no_spoof_or_replay = ~logical(grammar.attack_detected);
    case 'sweep_jamming'
      expected.jammer_detected = true;
      expected.jammer_type = 'sweep';
      expected.attack_type = 'none';
      checks.jammer_detected = logical(eccm.jammer_detected);
      checks.jammer_type = strcmp(eccm.jammer_type, 'sweep');
      checks.no_spoof_or_replay = ~logical(grammar.attack_detected);
    case 'telemetry_spoofing'
      expected.jammer_detected = false;
      expected.attack_type = 'telemetry_spoofing';
      checks.jammer_absent = ~logical(eccm.jammer_detected);
      checks.attack_detected = logical(grammar.attack_detected);
      checks.attack_type = strcmp(grammar.attack_type, 'telemetry_spoofing');
      checks.window_overlaps_truth = windows_overlap( ...
          grammar.anomaly_window_s, truth.attack_window_s);
    case 'replay_attack'
      expected.jammer_detected = false;
      expected.attack_type = 'replay_attack';
      checks.jammer_absent = ~logical(eccm.jammer_detected);
      checks.attack_detected = logical(grammar.attack_detected);
      checks.attack_type = strcmp(grammar.attack_type, 'replay_attack');
      checks.window_overlaps_truth = windows_overlap( ...
          grammar.anomaly_window_s, truth.attack_window_s);
    otherwise
      checks.known_scenario = false;
  end
end

% -------------------------------------------------------------------------
function ok = all_checks(checks)
  names = fieldnames(checks);
  ok = true;
  for k = 1:numel(names)
    ok = ok && logical(checks.(names{k}));
  end
end

% -------------------------------------------------------------------------
function ok = windows_overlap(a, b)
  if numel(a) ~= 2 || numel(b) ~= 2 || any(~isfinite(a)) || any(~isfinite(b))
    ok = false;
  else
    ok = (a(2) >= b(1)) && (a(1) <= b(2));
  end
end

% -------------------------------------------------------------------------
function value = ternary(condition, yes, no)
  if condition
    value = yes;
  else
    value = no;
  end
end

% -------------------------------------------------------------------------
function result = do_stream(opts, ~)
% One-line stdout contract for an autonomous agent. No status chatter here.
  cfg = make_cfg(opts.seed);
  scenario = choose_scenario(opts, cfg, 'nominal');
  seed = cfg.sim.seed;
  [tm, ~] = synth_telemetry(cfg, scenario, seed);
  eccm = eccm_fhss(tm, cfg);
  grammar = grammar_detector(tm, cfg, eccm);
  rec = build_summary('cli_eccm.stream', 'telemetry', scenario, seed, ...
                      tm, eccm, grammar);
  fprintf('%s\n', jsonencode(rec));
  result = struct('command', 'stream', 'scenario', scenario, ...
                  'seed', seed, 'record', rec, 'cfg', cfg);
end

% -------------------------------------------------------------------------
function result = do_demo(opts, root)
  cfg = make_cfg(opts.seed);
  seed = cfg.sim.seed;
  if isempty(opts.out_dir)
    opts.out_dir = fullfile(root, 'results');
  end
  if isempty(opts.plot)
    opts.plot = fullfile(root, 'docs', 'images', 'eccm_report.png');
  end
  ensure_dir(opts.out_dir);
  ensure_parent(opts.plot);

  % Panels 1-2: a dynamic sweep jammer demonstrates adaptive blacklisting.
  jamming_scenario = 'sweep_jamming';
  [tm_j, truth_j] = synth_telemetry(cfg, jamming_scenario, seed);
  eccm_j = eccm_fhss(tm_j, cfg);
  grammar_j = grammar_detector(tm_j, cfg, eccm_j);
  jamming_jsonl = fullfile(opts.out_dir, ...
      sprintf('demo_%s_seed%d.jsonl', jamming_scenario, seed));
  jamming_report = fullfile(opts.out_dir, ...
      sprintf('demo_%s_report_seed%d.jsonl', jamming_scenario, seed));
  write_frame_jsonl(jamming_jsonl, tm_j, jamming_scenario, seed, cfg);
  write_jsonl_records(jamming_report, ...
      demo_records(jamming_scenario, seed, tm_j, eccm_j, grammar_j, ...
                   truth_j, jamming_jsonl)); %#ok<NASGU>

  % Panels 3-4: spoofing gives a clear physical residual and SAX window.
  spoof_scenario = 'telemetry_spoofing';
  [tm_s, truth_s] = synth_telemetry(cfg, spoof_scenario, seed);
  eccm_s = eccm_fhss(tm_s, cfg);
  grammar_s = grammar_detector(tm_s, cfg, eccm_s);
  spoof_jsonl = fullfile(opts.out_dir, ...
      sprintf('demo_%s_seed%d.jsonl', spoof_scenario, seed));
  spoof_report = fullfile(opts.out_dir, ...
      sprintf('demo_%s_report_seed%d.jsonl', spoof_scenario, seed));
  write_frame_jsonl(spoof_jsonl, tm_s, spoof_scenario, seed, cfg);
  write_jsonl_records(spoof_report, ...
      demo_records(spoof_scenario, seed, tm_s, eccm_s, grammar_s, ...
                   truth_s, spoof_jsonl));

  report = struct('cfg', cfg, ...
                  'telemetry', tm_s, ...
                  'eccm_telemetry', tm_j, ...
                  'eccm', eccm_j, ...
                  'grammar', grammar_s, ...
                  'title', 'Signal Grammar Anomaly: adaptive FHSS ECCM + physical/SAX spoofing evidence');
  render_eccm_report(report, opts.plot);

  result = struct('command', 'demo', 'seed', seed, ...
                  'out_dir', opts.out_dir, 'plot', opts.plot, ...
                  'jamming_jsonl', jamming_jsonl, ...
                  'jamming_report', jamming_report, ...
                  'spoof_jsonl', spoof_jsonl, ...
                  'spoof_report', spoof_report, ...
                  'eccm', eccm_j, 'grammar', grammar_s, 'cfg', cfg);
  fprintf('demo: sample JSONL + report written under %s\n', opts.out_dir);
  fprintf('demo: four-panel PNG -> %s\n', opts.plot);
end

% -------------------------------------------------------------------------
function records = demo_records(scenario, seed, tm, eccm, grammar, ...
                                truth, input_path)
  rec = build_summary('cli_eccm.demo', 'summary', scenario, seed, ...
                      tm, eccm, grammar);
  rec.input_jsonl = input_path;
  rec.truth = struct('attack_window_s', window_json(truth.attack_window_s), ...
                     'attack_type', char(truth.attack_type));
  records = {rec};
  records = append_event_records(records, 'cli_eccm.demo', scenario, ...
                                 seed, eccm, grammar);
end

% -------------------------------------------------------------------------
function write_jsonl_records(path, records)
  fid = open_output(path);
  cleanup = onCleanup(@() fclose(fid)); %#ok<NASGU>
  for k = 1:numel(records)
    fprintf(fid, '%s\n', jsonencode(records{k}));
  end
end

% -------------------------------------------------------------------------
function fid = open_output(path)
  ensure_parent(path);
  fid = fopen(path, 'w');
  if fid < 0
    error('cli_eccm:ioError', 'Could not open output JSONL: %s', path);
  end
end

% -------------------------------------------------------------------------
function value = finite_or(value, fallback)
  if isempty(value) || ~isscalar(value) || ~isfinite(value)
    value = fallback;
  else
    value = double(value);
  end
end

% -------------------------------------------------------------------------
function value = window_json(window)
  if numel(window) == 2 && all(isfinite(window))
    value = double(window(:)');
  else
    value = [];
  end
end

% -------------------------------------------------------------------------
function value = row_json(values)
  if isempty(values)
    value = [];
  else
    value = double(values(:)');
    value = value(isfinite(value));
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
function ensure_dir(path)
  if ~isempty(path) && exist(path, 'dir') ~= 7
    [ok, message] = mkdir(path);
    if ~ok
      error('cli_eccm:ioError', 'Could not create directory %s: %s', ...
            path, message);
    end
  end
end

% -------------------------------------------------------------------------
% Command-line entry point.  Octave executes trailing script code when this
% function file is invoked as a script (e.g. ./tools/cli_eccm.m simulate ...).
% When the file is merely added to the path and cli_eccm(...) is called from
% --eval, argv() begins with Octave's own flags and this block does nothing.
if ~isempty(argv()) && any(strcmp(argv(){1}, ...
      {'simulate', 'detect', 'verify', 'stream', 'demo', 'help', ...
       '--help', '-h'}))
  try
    cli_eccm(argv(){:});
  catch err
    fprintf(2, 'cli_eccm: %s\n', err.message);
    exit(1);
  end
end
