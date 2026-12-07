function state = configure_headless_graphics()
% CONFIGURE_HEADLESS_GRAPHICS  Safe plotting defaults for CI / no-DISPLAY runs.
%
%   STATE = CONFIGURE_HEADLESS_GRAPHICS() detects whether Octave is running
%   without an X11/Wayland display or inside a CI job (CI=true/1). In that
%   case it switches to the gnuplot toolkit, makes new figures invisible and
%   selects DejaVu Sans, a font that is commonly available in minimal Linux
%   containers.  The function is deliberately non-fatal: if a toolkit or
%   property cannot be changed, the current setting is retained and a warning
%   is emitted.  This keeps PNG generation usable on headless builders while
%   leaving desktop sessions untouched.
%
%   STATE fields:
%     headless  true when no DISPLAY is present or CI is true/1
%     display   value of the DISPLAY environment variable
%     ci        true when CI is true/1
%     toolkit   graphics toolkit active after configuration
%     font      default font requested for axes/text
%
%   See also RENDER_ECCM_REPORT, CLI_ECCM.

  display = getenv('DISPLAY');
  ci_value = lower(strtrim(getenv('CI')));
  is_ci = any(strcmp(ci_value, {'1', 'true', 'yes', 'on'}));
  headless = isempty(strtrim(display)) || is_ci;

  state = struct('headless', logical(headless), ...
                 'display', display, ...
                 'ci', logical(is_ci), ...
                 'toolkit', graphics_toolkit(), ...
                 'font', 'DejaVu Sans');

  if ~headless
    return;
  end

  % gnuplot is the most reliable toolkit when no display server exists.
  try
    graphics_toolkit('gnuplot');
    state.toolkit = graphics_toolkit();
  catch err
    warning('configure_headless_graphics:toolkit', ...
            'Could not select the gnuplot toolkit: %s', err.message);
    state.toolkit = graphics_toolkit();
  end

  try
    set(0, 'defaultfigurevisible', 'off');
  catch err
    warning('configure_headless_graphics:figureVisible', ...
            'Could not make figures invisible: %s', err.message);
  end

  % DejaVu Sans is present on the project's Linux/CI target images.
  font_properties = {'defaultaxesfontname', ...
                     'defaulttextfontname', ...
                     'defaultuicontrolfontname'};
  for k = 1:numel(font_properties)
    try
      set(0, font_properties{k}, state.font);
    catch err
      warning('configure_headless_graphics:font', ...
              'Could not set %s: %s', font_properties{k}, err.message);
    end
  end

  try
    set(0, 'defaultaxesfontsize', 10);
    set(0, 'defaulttextfontsize', 10);
    set(0, 'defaultlinelinewidth', 1.0);
  catch err
    warning('configure_headless_graphics:fontSize', ...
            'Could not set default font sizes: %s', err.message);
  end
end
