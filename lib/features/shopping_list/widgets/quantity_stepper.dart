import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/utils/quantity.dart';

/// A premium stepper-style quantity selector component with Material Design 3 styling
///
/// Features:
/// - Aceita decimais ao digitar (ex.: 1,5); os botões somam e subtraem 1
/// - Increment/decrement buttons with ripple effects
/// - Haptic feedback on value changes
/// - 150ms smooth animations
/// - Comprehensive accessibility support
/// - Production-ready with error handling
class QuantityStepper extends StatefulWidget {
  const QuantityStepper({
    super.key,
    required this.value,
    required this.onChanged,
    this.enabled = true,
    this.width,
    this.margin,
  });

  /// Current quantity value
  final double value;

  /// Callback when value changes
  final ValueChanged<double> onChanged;

  /// Whether the stepper is enabled
  final bool enabled;

  /// Optional fixed width
  final double? width;

  /// Optional margin
  final EdgeInsets? margin;

  @override
  State<QuantityStepper> createState() => _QuantityStepperState();
}

class _QuantityStepperState extends State<QuantityStepper>
    with SingleTickerProviderStateMixin {
  late AnimationController _animationController;
  late Animation<double> _scaleAnimation;
  DateTime? _lastTapTime;
  static const _tapDebounceMs = 50;

  // Direct edit state
  bool _isEditing = false;
  late TextEditingController _textController;
  late FocusNode _focusNode;

  @override
  void initState() {
    super.initState();
    _animationController = AnimationController(
      duration: const Duration(milliseconds: 150),
      vsync: this,
    );
    _scaleAnimation = Tween<double>(begin: 1.0, end: 0.95).animate(
      CurvedAnimation(parent: _animationController, curve: Curves.easeInOut),
    );

    // Initialize text controller and focus node for direct editing
    _textController = TextEditingController(text: formatQuantity(widget.value));
    _focusNode = FocusNode();
    _focusNode.addListener(_onFocusChange);
  }

  @override
  void didUpdateWidget(QuantityStepper oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Sync text controller when value changes externally (not during editing)
    if (!_isEditing && widget.value != oldWidget.value) {
      _textController.text = formatQuantity(widget.value);
    }
  }

  @override
  void dispose() {
    _animationController.dispose();
    _focusNode.removeListener(_onFocusChange);
    _focusNode.dispose();
    _textController.dispose();
    super.dispose();
  }

  void _onFocusChange() {
    if (!_focusNode.hasFocus && _isEditing) {
      _finishEditing();
    }
  }

  bool get _canDecrement => widget.enabled && widget.value > 1;
  bool get _canIncrement => widget.enabled && widget.value < maxQuantity;

  void _handleDecrement() {
    if (!_canDecrement) return;
    if (_isDebouncedTap()) return;

    _triggerHapticFeedback();
    _playAnimation();

    // Abaixo de 1, só digitando
    _step(widget.value > 2 ? widget.value - 1 : 1);
  }

  void _handleIncrement() {
    if (!_canIncrement) return;
    if (_isDebouncedTap()) return;

    _triggerHapticFeedback();
    _playAnimation();

    _step(widget.value + 1);
  }

  void _step(double value) {
    final newValue = parseQuantity(value.toString())!;
    _textController.text = formatQuantity(newValue);
    widget.onChanged(newValue);
  }

  bool _isDebouncedTap() {
    final now = DateTime.now();
    if (_lastTapTime != null &&
        now.difference(_lastTapTime!).inMilliseconds < _tapDebounceMs) {
      return true;
    }
    _lastTapTime = now;
    return false;
  }

  void _triggerHapticFeedback() {
    HapticFeedback.lightImpact();
  }

  void _playAnimation() {
    _animationController.forward().then((_) {
      _animationController.reverse();
    });
  }

  /// Start direct editing mode
  void _startEditing() {
    if (!widget.enabled) return;
    setState(() {
      _isEditing = true;
      _textController.text = formatQuantity(widget.value);
      _textController.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _textController.text.length,
      );
    });
    // Request focus after the frame to ensure TextField is built
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _focusNode.requestFocus();
    });
  }

  /// Finish editing and validate the input
  void _finishEditing() {
    if (!_isEditing) return;

    // Um texto inválido volta para a última quantidade aceita
    setState(() => _isEditing = false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Container(
      width: widget.width,
      height: 48,
      margin: widget.margin,
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: colorScheme.outline.withOpacity(0.2),
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.05),
            blurRadius: 4,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Semantics(
        label:
            'Quantidade: ${formatQuantity(widget.value)}. Toque para editar.',
        value: formatQuantity(widget.value),
        hint: 'Use os botões para ajustar ou toque para digitar',
        child: Row(
          children: [
            // Decrement Button
            _StepperButton(
              icon: Icons.remove,
              onPressed: _canDecrement ? _handleDecrement : null,
              enabled: _canDecrement,
              colorScheme: colorScheme,
              semanticLabel: 'Diminuir quantidade',
              isLeft: true,
            ),

            // Divider
            Container(
              width: 1,
              height: 24,
              color: colorScheme.outline.withOpacity(0.1),
            ),

            // Center Display - Tappable for direct edit
            Expanded(
              child: GestureDetector(
                onTap: widget.enabled && !_isEditing ? _startEditing : null,
                behavior: HitTestBehavior.opaque,
                child: AnimatedBuilder(
                  animation: _scaleAnimation,
                  builder: (context, child) {
                    return Transform.scale(
                      scale: _scaleAnimation.value,
                      child: child,
                    );
                  },
                  child: Container(
                    alignment: Alignment.center,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: _isEditing
                        ? TextField(
                            controller: _textController,
                            focusNode: _focusNode,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            // Vale já ao digitar: salvar não tira o foco daqui
                            onChanged: (text) {
                              final value = parseQuantity(text);
                              if (value != null) widget.onChanged(value);
                            },
                            textAlign: TextAlign.center,
                            inputFormatters: [
                              FilteringTextInputFormatter.allow(
                                RegExp(r'^\d{0,5}([.,]\d{0,3})?'),
                              ),
                            ],
                            decoration: const InputDecoration(
                              border: InputBorder.none,
                              contentPadding: EdgeInsets.zero,
                              isDense: true,
                            ),
                            style: theme.textTheme.labelLarge?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: colorScheme.onSurface,
                            ),
                            onSubmitted: (_) => _finishEditing(),
                            onEditingComplete: _finishEditing,
                          )
                        : Text(
                            formatQuantity(widget.value),
                            style: theme.textTheme.labelLarge?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: widget.enabled
                                  ? colorScheme.onSurface
                                  : colorScheme.onSurface.withOpacity(0.38),
                            ),
                          ),
                  ),
                ),
              ),
            ),

            // Divider
            Container(
              width: 1,
              height: 24,
              color: colorScheme.outline.withOpacity(0.1),
            ),

            // Increment Button
            _StepperButton(
              icon: Icons.add,
              onPressed: _canIncrement ? _handleIncrement : null,
              enabled: _canIncrement,
              colorScheme: colorScheme,
              semanticLabel: 'Aumentar quantidade',
              isLeft: false,
            ),
          ],
        ),
      ),
    );
  }
}

/// Internal button widget for the stepper
class _StepperButton extends StatefulWidget {
  const _StepperButton({
    required this.icon,
    required this.onPressed,
    required this.enabled,
    required this.colorScheme,
    required this.semanticLabel,
    required this.isLeft,
  });

  final IconData icon;
  final VoidCallback? onPressed;
  final bool enabled;
  final ColorScheme colorScheme;
  final String semanticLabel;
  final bool isLeft;

  @override
  State<_StepperButton> createState() => _StepperButtonState();
}

class _StepperButtonState extends State<_StepperButton> {
  bool _isPressed = false;

  @override
  Widget build(BuildContext context) {
    final isIncrement = !widget.isLeft;

    return Semantics(
      button: true,
      label: widget.semanticLabel,
      enabled: widget.enabled,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: widget.onPressed,
          onTapDown: (_) => setState(() => _isPressed = true),
          onTapUp: (_) => setState(() => _isPressed = false),
          onTapCancel: () => setState(() => _isPressed = false),
          borderRadius: BorderRadius.horizontal(
            left: widget.isLeft ? const Radius.circular(12) : Radius.zero,
            right: !widget.isLeft ? const Radius.circular(12) : Radius.zero,
          ),
          splashColor: isIncrement
              ? widget.colorScheme.primary.withOpacity(0.2)
              : widget.colorScheme.surface.withOpacity(0.2),
          highlightColor: isIncrement
              ? widget.colorScheme.primary.withOpacity(0.1)
              : widget.colorScheme.surface.withOpacity(0.1),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            curve: Curves.easeInOut,
            width: 32,
            height: 48,
            decoration: BoxDecoration(
              color: _getBackgroundColor(),
              borderRadius: BorderRadius.horizontal(
                left: widget.isLeft ? const Radius.circular(12) : Radius.zero,
                right: !widget.isLeft ? const Radius.circular(12) : Radius.zero,
              ),
            ),
            child: Icon(widget.icon, size: 24, color: _getIconColor()),
          ),
        ),
      ),
    );
  }

  Color _getBackgroundColor() {
    final isIncrement = !widget.isLeft;

    if (!widget.enabled) {
      return widget.colorScheme.surface.withOpacity(0.5);
    }

    if (isIncrement) {
      return _isPressed
          ? widget.colorScheme.secondary.withOpacity(0.9)
          : widget.colorScheme.secondary;
    }

    return _isPressed
        ? widget.colorScheme.surface.withOpacity(0.8)
        : widget.colorScheme.surface;
  }

  Color _getIconColor() {
    final isIncrement = !widget.isLeft;

    if (!widget.enabled) {
      return widget.colorScheme.onSurface.withOpacity(0.38);
    }

    if (isIncrement) {
      return widget.colorScheme.onPrimary;
    }

    return widget.colorScheme.onSurfaceVariant;
  }
}
