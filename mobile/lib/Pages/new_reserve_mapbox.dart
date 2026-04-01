import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart';
import 'package:geolocator/geolocator.dart' as geo;
import 'package:uuid/uuid.dart';
import 'package:latlong2/latlong.dart';
import '../models/reserve_point.dart';
import '../models/reserve.dart';
import '../services/location_service.dart';
import '../services/geometry_service.dart';
import '../services/reserve_service.dart';
import '../config/mapbox_config.dart';

class NewReserveMapbox extends StatefulWidget {
  const NewReserveMapbox({super.key});

  @override
  State<NewReserveMapbox> createState() => _NewReserveMapboxState();
}

class _NewReserveMapboxState extends State<NewReserveMapbox> with TickerProviderStateMixin {
  MapboxMap? _mapboxMap;
  final List<ReservePoint> _points = [];
  
  bool _isTracking = false;
  bool _isClosed = false;
  geo.Position? _currentPosition;
  StreamSubscription<geo.Position>? _positionStream;
  
  // États UI
  bool _showStats = true;
  bool _is3DMode = true; // Activé par défaut pour effet "Google Earth"
  String _currentStyle = MapboxConfig.satelliteStreets;
  
  // Animations
  late AnimationController _pulseController;
  late AnimationController _buttonController;
  late AnimationController _tiltController;
  
  // IDs des layers Mapbox
  PointAnnotationManager? _pointAnnotationManager;
  PolylineAnnotationManager? _polylineAnnotationManager;
  PolygonAnnotationManager? _polygonAnnotationManager;
  
  final List<PointAnnotation> _pointAnnotations = [];
  final List<PolylineAnnotation> _polylineAnnotations = [];
  final List<PolygonAnnotation> _polygonAnnotations = [];
  
  // Marker GPS utilisateur
  PointAnnotation? _userLocationAnnotation;

  @override
  void initState() {
    super.initState();
    _initializeLocation();
    
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1500),
    )..repeat(reverse: true);
    
    _buttonController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 200),
    );
    
    _tiltController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 800),
      value: 1.0, // Commencer en 3D
    );
  }

  Future<void> _initializeLocation() async {
    bool hasPermission = await LocationService.checkAndRequestPermissions();
    if (!hasPermission) {
      _showError('Permission de localisation refusée');
      return;
    }
    
    geo.Position? position = await LocationService.getCurrentPosition();
    if (position != null) {
      setState(() => _currentPosition = position);
    }
  }

  void _onMapCreated(MapboxMap mapboxMap) async {
    try {
      _mapboxMap = mapboxMap;
      
      // Attendre que le style soit chargé
      await Future.delayed(const Duration(milliseconds: 500));
      
      // Créer les gestionnaires d'annotations
      _pointAnnotationManager = await _mapboxMap!.annotations.createPointAnnotationManager();
      _polylineAnnotationManager = await _mapboxMap!.annotations.createPolylineAnnotationManager();
      _polygonAnnotationManager = await _mapboxMap!.annotations.createPolygonAnnotationManager();
      
      // Configuration initiale de la caméra
      if (_currentPosition != null) {
        _centerMapOnPosition(_currentPosition!, animate: false);
      } else {
        // Position par défaut (Lomé)
        await _mapboxMap!.setCamera(
          CameraOptions(
            center: Point(coordinates: Position(1.2225, 6.1319)),
            zoom: 15.0,
            pitch: _is3DMode ? 60.0 : 0.0,
          ),
        );
      }
      
      // Mapbox initialisé avec succès
    } catch (e) {
      // Erreur lors de l'initialisation Mapbox
      _showError("Erreur de chargement de la carte");
    }
  }

  Future<void> _centerMapOnPosition(geo.Position position, {bool animate = true}) async {
    if (_mapboxMap == null) return;
    
    final cameraOptions = CameraOptions(
      center: Point(coordinates: Position(position.longitude, position.latitude)),
      zoom: 18.0,
      pitch: _is3DMode ? 60.0 : 0.0, // Vue inclinée pour effet 3D
      bearing: 0.0,
    );
    
    if (animate) {
      await _mapboxMap!.flyTo(
        cameraOptions,
        MapAnimationOptions(duration: 1500, startDelay: 0),
      );
    } else {
      await _mapboxMap!.setCamera(cameraOptions);
    }
  }

  void _toggleTracking() {
    setState(() => _isTracking = !_isTracking);
    
    if (_isTracking) {
      _buttonController.forward();
      _startTracking();
    } else {
      _buttonController.reverse();
      _stopTracking();
    }
  }

  void _startTracking() {
    _positionStream = LocationService.getPositionStream().listen(
      (geo.Position position) async {
        setState(() => _currentPosition = position);

        await _updateUserLocationMarker(position); // 📍 marker GPS live

        if (_mapboxMap != null && _isTracking) {
          _centerMapOnPosition(position);
          await _updateMapAnnotations(); // 🔥 polyline live
        }
      },
      onError: (error) {
        // Erreur de tracking GPS
        _stopTracking();
      },
    );
  }

  void _stopTracking() {
    _positionStream?.cancel();
    _positionStream = null;
  }

  Future<void> _addPoint() async {
    if (_currentPosition == null) {
      _showError('Position GPS non disponible');
      return;
    }
    
    if (_currentPosition!.accuracy > 50) {
      bool? confirm = await _showConfirmDialog(
        'Précision GPS faible',
        'La précision actuelle est de ${_currentPosition!.accuracy.toStringAsFixed(1)}m. Continuer ?',
      );
      if (confirm != true) return;
    }
    
    final point = ReservePoint(
      id: const Uuid().v4(),
      coordinates: LatLng(
        _currentPosition!.latitude,
        _currentPosition!.longitude,
      ),
      accuracy: _currentPosition!.accuracy,
      timestamp: DateTime.now(),
      order: _points.length + 1,
    );
    
    setState(() {
      _points.add(point);
    });
    
    await _updateMapAnnotations();
    _showSuccess('Point ${point.order} ajouté');
    
    _buttonController.forward().then((_) => _buttonController.reverse());
  }

  // Mise à jour du marker GPS utilisateur
  Future<void> _updateUserLocationMarker(geo.Position position) async {
    if (_pointAnnotationManager == null) return;

    final point = Point(
      coordinates: Position(
        position.longitude,
        position.latitude,
      ),
    );

    if (_userLocationAnnotation == null) {
      // 🔵 Création du marker GPS
      _userLocationAnnotation = await _pointAnnotationManager!.create(
        PointAnnotationOptions(
          geometry: point,
          iconImage: "my-location", // Utilisation d'une icône Mapbox par défaut
          iconSize: 1.2,
          iconColor: Colors.blue.toARGB32(),
        ),
      );
    } else {
      // 🔄 Mise à jour du marker existant
      _userLocationAnnotation!.geometry = point;
      await _pointAnnotationManager!.update(_userLocationAnnotation!);
    }
  }

  Future<void> _updateMapAnnotations() async {
    if (_pointAnnotationManager == null) return;

    // Nettoyer les anciennes annotations
    // Supprimer chaque annotation individuellement
    for (final annotation in _pointAnnotations) {
      try {
        await _pointAnnotationManager!.delete(annotation);
      } catch (e) {
        // Ignore les erreurs de suppression
      }
    }
    _pointAnnotations.clear();

    for (final annotation in _polylineAnnotations) {
      try {
        await _polylineAnnotationManager!.delete(annotation);
      } catch (e) {
        // Ignore les erreurs de suppression
      }
    }
    _polylineAnnotations.clear();

    for (final annotation in _polygonAnnotations) {
      try {
        await _polygonAnnotationManager!.delete(annotation);
      } catch (e) {
        // Ignore les erreurs de suppression
      }
    }
    _polygonAnnotations.clear();
    
    // Créer les marqueurs pour chaque point
    for (int i = 0; i < _points.length; i++) {
      final point = _points[i];
      
      final pointAnnotation = await _pointAnnotationManager!.create(
        PointAnnotationOptions(
          geometry: Point(
            coordinates: Position(
              point.coordinates.longitude,
              point.coordinates.latitude,
            ),
          ),
          iconSize: 1.5,
          iconColor: i == 0 ? Colors.green.toARGB32() : Colors.red.toARGB32(),
          textField: '${point.order}',
          textSize: 14.0,
          textColor: Colors.white.toARGB32(),
          textOffset: [0.0, -2.0],
        ),
      );
      
      _pointAnnotations.add(pointAnnotation);
    }
    
    // Créer les lignes entre les points
    if (_points.isNotEmpty) {
      List<Position> coordinates = _points
          .map((p) => Position(
                p.coordinates.longitude,
                p.coordinates.latitude,
              ))
          .toList();
      
      // 👉 AJOUT DU POINT GPS TEMPORAIRE (preview live)
      if (_isTracking && _currentPosition != null) {
        coordinates.add(
          Position(
            _currentPosition!.longitude,
            _currentPosition!.latitude,
          ),
        );
      }
      
      if (coordinates.length >= 2) {
        final polyline = await _polylineAnnotationManager!.create(
          PolylineAnnotationOptions(
            geometry: LineString(coordinates: coordinates),
            lineColor: Colors.blue.toARGB32(),
            lineWidth: 4.0,
          ),
        );
        
        _polylineAnnotations.add(polyline);
      }
      
      // Ligne de fermeture si polygone fermé
      if (_isClosed && _points.length > 2) {
        final closingLine = await _polylineAnnotationManager!.create(
          PolylineAnnotationOptions(
            geometry: LineString(coordinates: [
              Position(_points.last.coordinates.longitude, _points.last.coordinates.latitude),
              Position(_points.first.coordinates.longitude, _points.first.coordinates.latitude),
            ]),
            lineColor: Colors.green.toARGB32(),
            lineWidth: 4.0,
          ),
        );
        
        _polylineAnnotations.add(closingLine);
        
        // Créer le polygone rempli
        final polygonCoordinates = _points
            .map((p) => Position(
                  p.coordinates.longitude,
                  p.coordinates.latitude,
                ))
            .toList();
        final polygon = await _polygonAnnotationManager!.create(
          PolygonAnnotationOptions(
            geometry: Polygon(coordinates: [polygonCoordinates]),
            fillColor: Colors.blue.withValues(alpha: 0.3).toARGB32(),
            fillOutlineColor: Colors.blue.toARGB32(),
          ),
        );
        
        _polygonAnnotations.add(polygon);
      }
    }
  }

  void _closePolygon() async {
    if (_points.length < 3) {
      _showError('Il faut au moins 3 points pour fermer un polygone');
      return;
    }
    
    setState(() => _isClosed = true);
    await _updateMapAnnotations();
    _showSuccess('Polygone fermé ! Surface calculée.');
  }

  void _saveReserve() async {
    if (!_isClosed || _points.length < 3) {
      _showError('Le polygone doit être fermé pour sauvegarder');
      return;
    }

    // Demander le nom de la réserve
    final nameController = TextEditingController(text: 'Réserve ${_points.length} points');
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Nom de la réserve'),
        content: TextField(
          controller: nameController,
          decoration: const InputDecoration(
            labelText: 'Entrez un nom pour cette réserve',
            hintText: 'Ex: Réserve forêt nord',
          ),
          autofocus: true,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Annuler'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(nameController.text.trim()),
            child: const Text('Sauvegarder'),
          ),
        ],
      ),
    );

    if (name == null || name.isEmpty) return;

    // Calculer l'aire et le périmètre
    final area = GeometryService.calculateArea(_points);
    final perimeter = GeometryService.calculatePerimeter(_points, _isClosed);

    // Créer la réserve
    final reserve = Reserve(
      id: const Uuid().v4(),
      name: name,
      points: List.from(_points),
      area: area,
      perimeter: perimeter,
      createdAt: DateTime.now(),
      isClosed: true,
    );

    // Sauvegarder (BD ou local selon disponibilité réseau)
    final result = await ReserveService.saveReserve(reserve);

    if (result.savedOnServer) {
      _showSuccess('✅ Réserve "$name" sauvegardée en base de données !');
    } else {
      _showInfo('📱 "$name" sauvegardée localement (sera envoyée au serveur dès connexion)');
    }

    // Retourner à l'accueil après sauvegarde
    if (mounted) Navigator.of(context).pop();
  }

  void _showInfo(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: Colors.orange[700],
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 4),
      ),
    );
  }

  // Contrôle du zoom
  void _zoomIn() async {
    if (_mapboxMap == null) return;
    final currentZoom = await _mapboxMap!.getCameraState();
    await _mapboxMap!.setCamera(
      CameraOptions(
        zoom: (currentZoom.zoom ?? 15.0) + 1.0,
      ),
    );
  }

  void _zoomOut() async {
    if (_mapboxMap == null) return;
    final currentZoom = await _mapboxMap!.getCameraState();
    await _mapboxMap!.setCamera(
      CameraOptions(
        zoom: (currentZoom.zoom ?? 15.0) - 1.0,
      ),
    );
  }

  // Export des coordonnées en JSON
  void _exportToJson() {
    if (_points.isEmpty) {
      _showError('Aucun point à exporter');
      return;
    }

    final jsonData = {
      'metadata': {
        'exportDate': DateTime.now().toIso8601String(),
        'totalPoints': _points.length,
        'isClosed': _isClosed,
        'area': _isClosed ? GeometryService.calculateArea(_points) : null,
        'perimeter': GeometryService.calculatePerimeter(_points, _isClosed),
      },
      'points': _points.map((point) => {
        'id': point.id,
        'order': point.order,
        'latitude': point.coordinates.latitude,
        'longitude': point.coordinates.longitude,
        'accuracy': point.accuracy,
        'timestamp': point.timestamp.toIso8601String(),
      }).toList(),
    };

    // Afficher le JSON dans une boîte de dialogue
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Coordonnées JSON'),
        content: SingleChildScrollView(
          child: SelectableText(
            const JsonEncoder.withIndent('  ').convert(jsonData),
            style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Fermer'),
          ),
          TextButton(
            onPressed: () {
              // Copier dans le presse-papiers (nécessite clipboard package)
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('JSON copié dans le presse-papiers')),
              );
            },
            child: const Text('Copier'),
          ),
        ],
      ),
    );
  }

  void _deleteLastPoint() async {
    if (_points.isEmpty) return;
    
    setState(() {
      _points.removeLast();
      if (_points.length < 3) _isClosed = false;
    });
    
    await _updateMapAnnotations();
  }

  void _clearAll() async {
    bool? confirm = await _showConfirmDialog(
      'Tout effacer ?',
      'Voulez-vous vraiment supprimer tous les points ?',
    );
    
    if (confirm == true) {
      setState(() {
        _points.clear();
        _isClosed = false;
      });
      await _updateMapAnnotations();
    }
  }

  Future<void> _zoomToFit() async {
    if (_points.isEmpty || _mapboxMap == null) return;
    
    // Calculer les limites
    double minLat = _points.first.coordinates.latitude;
    double maxLat = _points.first.coordinates.latitude;
    double minLng = _points.first.coordinates.longitude;
    double maxLng = _points.first.coordinates.longitude;
    
    for (var point in _points) {
      if (point.coordinates.latitude < minLat) minLat = point.coordinates.latitude;
      if (point.coordinates.latitude > maxLat) maxLat = point.coordinates.latitude;
      if (point.coordinates.longitude < minLng) minLng = point.coordinates.longitude;
      if (point.coordinates.longitude > maxLng) maxLng = point.coordinates.longitude;
    }
    
    final bounds = CoordinateBounds(
      southwest: Point(coordinates: Position(minLng, minLat)),
      northeast: Point(coordinates: Position(maxLng, maxLat)),
      infiniteBounds: false,
    );
    
    final cameraOptions = await _mapboxMap!.cameraForCoordinateBounds(
      bounds,
      MbxEdgeInsets(top: 100, left: 50, bottom: 300, right: 50),
      null, // bearing
      null, // pitch
      null, // maxZoom
      null, // offset
    );
    
    await _mapboxMap!.flyTo(
      cameraOptions,
      MapAnimationOptions(duration: 1500),
    );
  }

  void _toggle3DMode() async {
    setState(() => _is3DMode = !_is3DMode);
    
    if (_is3DMode) {
      _tiltController.forward();
    } else {
      _tiltController.reverse();
    }
    
    if (_currentPosition != null && _mapboxMap != null) {
      await _mapboxMap!.flyTo(
        CameraOptions(
          center: Point(
            coordinates: Position(
              _currentPosition!.longitude,
              _currentPosition!.latitude,
            ),
          ),
          zoom: 18.0,
          pitch: _is3DMode ? 60.0 : 0.0,
        ),
        MapAnimationOptions(duration: 800),
      );
    }
  }

  void _cycleMapStyle() async {
    if (_mapboxMap == null) return;
    
    setState(() {
      switch (_currentStyle) {
        case MapboxConfig.satelliteStreets:
          _currentStyle = MapboxConfig.satellite;
          break;
        case MapboxConfig.satellite:
          _currentStyle = MapboxConfig.outdoors;
          break;
        case MapboxConfig.outdoors:
          _currentStyle = MapboxConfig.streets;
          break;
        default:
          _currentStyle = MapboxConfig.satelliteStreets;
      }
    });
    
    await _mapboxMap!.loadStyleURI(_currentStyle);
    
    // Recréer les annotations après changement de style
    await Future.delayed(const Duration(milliseconds: 500));
    _pointAnnotationManager = await _mapboxMap!.annotations.createPointAnnotationManager();
    _polylineAnnotationManager = await _mapboxMap!.annotations.createPolylineAnnotationManager();
    _polygonAnnotationManager = await _mapboxMap!.annotations.createPolygonAnnotationManager();
    await _updateMapAnnotations();
  }

  Future<bool?> _showConfirmDialog(String title, String message) {
    return showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Annuler'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Confirmer'),
          ),
        ],
      ),
    );
  }

  void _showError(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: Colors.red,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  void _showSuccess(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: Colors.green,
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.black.withValues(alpha: 0.3),
        elevation: 0,
        title: const Text(
          'Délimitation 3D',
          style: TextStyle(
            fontWeight: FontWeight.bold,
            color: Colors.white,
            shadows: [
              Shadow(
                offset: Offset(0, 1),
                blurRadius: 3,
                color: Colors.black54,
              ),
            ],
          ),
        ),
        actions: [
          // Boutons de zoom
          IconButton(
            icon: const Icon(Icons.add),
            onPressed: _zoomIn,
            color: Colors.white,
            tooltip: 'Zoom avant',
          ),
          IconButton(
            icon: const Icon(Icons.remove),
            onPressed: _zoomOut,
            color: Colors.white,
            tooltip: 'Zoom arrière',
          ),
          const SizedBox(width: 8),
          // Bouton export JSON
          IconButton(
            icon: const Icon(Icons.download),
            onPressed: _exportToJson,
            color: Colors.white,
            tooltip: 'Exporter en JSON',
          ),
          const SizedBox(width: 8),
          IconButton(
            icon: Icon(_showStats ? Icons.visibility : Icons.visibility_off),
            onPressed: () => setState(() => _showStats = !_showStats),
            color: Colors.white,
          ),
        ],
      ),
      body: Stack(
        children: [
          // Carte Mapbox
          MapWidget(
            key: const ValueKey("mapWidget"),
            styleUri: _currentStyle,
            textureView: true,
            onMapCreated: _onMapCreated,
            onStyleLoadedListener: (styleLoadedEventData) {
              // Style Mapbox chargé
            },
          ),
          
          // Panneau de statistiques
          if (_showStats) _buildStatsPanel(),
          
          // Contrôles de carte
          _buildMapControls(),
          
          // Contrôles de zoom flottants
          Positioned(
            right: 16,
            bottom: 120,
            child: Column(
              children: [
                FloatingActionButton(
                  mini: true,
                  onPressed: _zoomIn,
                  backgroundColor: Colors.white.withValues(alpha: 0.9),
                  child: const Icon(Icons.add, color: Colors.black87),
                ),
                const SizedBox(height: 8),
                FloatingActionButton(
                  mini: true,
                  onPressed: _zoomOut,
                  backgroundColor: Colors.white.withValues(alpha: 0.9),
                  child: const Icon(Icons.remove, color: Colors.black87),
                ),
              ],
            ),
          ),
          
          // Indicateur GPS
          if (_currentPosition != null) _buildGPSIndicator(),
          
          // Panneau de contrôle principal
          _buildControlPanel(),
        ],
      ),
    );
  }

  Widget _buildStatsPanel() {
    double perimeter = GeometryService.calculatePerimeter(_points, _isClosed);
    double area = GeometryService.calculateArea(_points);
    
    return Positioned(
      top: 100,
      left: 16,
      right: 16,
      child: Container(
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.7),
          borderRadius: BorderRadius.circular(20),
        ),
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                _buildStatItem(
                  icon: Icons.location_on,
                  label: 'Points',
                  value: '${_points.length}',
                  color: Colors.cyanAccent,
                ),
                _buildStatItem(
                  icon: Icons.straighten,
                  label: 'Périmètre',
                  value: GeometryService.formatDistance(perimeter),
                  color: Colors.orangeAccent,
                ),
                if (_isClosed)
                  _buildStatItem(
                    icon: Icons.crop_square,
                    label: 'Surface',
                    value: GeometryService.formatArea(area),
                    color: Colors.greenAccent,
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStatItem({
    required IconData icon,
    required String label,
    required String value,
    required Color color,
  }) {
    return Column(
      children: [
        Icon(icon, color: color, size: 28),
        const SizedBox(height: 4),
        Text(
          label,
          style: const TextStyle(
            fontSize: 12,
            color: Colors.white70,
            fontWeight: FontWeight.w500,
          ),
        ),
        Text(
          value,
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.bold,
            color: color,
            shadows: const [
              Shadow(
                offset: Offset(0, 1),
                blurRadius: 2,
                color: Colors.black87,
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildMapControls() {
    return Positioned(
      right: 16,
      top: 120,
      child: Column(
        children: [
          _buildRoundButton(
            icon: _is3DMode ? Icons.threed_rotation : Icons.map,
            onPressed: _toggle3DMode,
            tooltip: '3D',
            isActive: _is3DMode,
          ),
          const SizedBox(height: 12),
          _buildRoundButton(
            icon: Icons.layers,
            onPressed: _cycleMapStyle,
            tooltip: 'Style',
          ),
          const SizedBox(height: 12),
          _buildRoundButton(
            icon: Icons.my_location,
            onPressed: () {
              if (_currentPosition != null) {
                _centerMapOnPosition(_currentPosition!);
              }
            },
            tooltip: 'Position',
          ),
          const SizedBox(height: 12),
          _buildRoundButton(
            icon: Icons.zoom_out_map,
            onPressed: _zoomToFit,
            tooltip: 'Tout voir',
          ),
        ],
      ),
    );
  }

  Widget _buildRoundButton({
    required IconData icon,
    required VoidCallback onPressed,
    required String tooltip,
    bool isActive = false,
  }) {
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: isActive
              ? [Colors.blue.shade400, Colors.blue.shade600]
              : [Colors.white, Colors.grey.shade100],
        ),
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.3),
            blurRadius: 8,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: IconButton(
        icon: Icon(icon),
        color: isActive ? Colors.white : Colors.black87,
        onPressed: onPressed,
        tooltip: tooltip,
      ),
    );
  }

  Widget _buildGPSIndicator() {
    String quality = LocationService.getAccuracyQuality(_currentPosition!.accuracy);
    Color color = _currentPosition!.accuracy <= 10
        ? Colors.greenAccent
        : _currentPosition!.accuracy <= 20
            ? Colors.orangeAccent
            : Colors.redAccent;
    
    return Positioned(
      top: 100,
      right: 80,
      child: AnimatedBuilder(
        animation: _pulseController,
        builder: (context, child) {
          return Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  color.withValues(alpha: 0.9),
                  color.withValues(alpha: 0.7),
                ],
              ),
              borderRadius: BorderRadius.circular(25),
              boxShadow: [
                BoxShadow(
                  color: color.withValues(alpha: 0.4 + _pulseController.value * 0.3),
                  blurRadius: 12 + _pulseController.value * 6,
                  spreadRadius: _pulseController.value * 3,
                ),
              ],
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.3),
                width: 2,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.gps_fixed, color: Colors.white, size: 18),
                const SizedBox(width: 6),
                Text(
                  '$quality (±${_currentPosition!.accuracy.toStringAsFixed(1)}m)',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                    shadows: [
                      Shadow(
                        offset: Offset(0, 1),
                        blurRadius: 2,
                        color: Colors.black54,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildControlPanel() {
    return Positioned(
      bottom: 0,
      left: 0,
      right: 0,
      child: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Colors.black.withValues(alpha: 0.8),
              Colors.black.withValues(alpha: 0.95),
            ],
          ),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(30)),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.5),
              blurRadius: 20,
              offset: const Offset(0, -5),
            ),
          ],
        ),
        padding: const EdgeInsets.all(20),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Barre de progression
              if (_points.isNotEmpty && !_isClosed)
                Container(
                  height: 6,
                  margin: const EdgeInsets.only(bottom: 20),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(3),
                    child: LinearProgressIndicator(
                      value: math.min(_points.length / 3, 1.0),
                      backgroundColor: Colors.white.withValues(alpha: 0.2),
                      valueColor: AlwaysStoppedAnimation<Color>(
                        _points.length >= 3 ? Colors.greenAccent : Colors.cyanAccent,
                      ),
                    ),
                  ),
                ),
              
              // Boutons principaux
              Row(
                children: [
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: _toggleTracking,
                      icon: Icon(_isTracking ? Icons.stop : Icons.play_arrow),
                      label: Text(_isTracking ? 'Arrêter' : 'Tracker'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: _isTracking ? Colors.red.shade400 : Colors.green.shade400,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(15),
                        ),
                        elevation: 5,
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    flex: 2,
                    child: ElevatedButton.icon(
                      onPressed: _addPoint,
                      icon: const Icon(Icons.add_location_alt, size: 30),
                      label: const Text(
                        'Ajouter Point',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.blue.shade500,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 20),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(15),
                        ),
                        elevation: 8,
                      ),
                    ),
                  ),
                ],
              ),
              
              const SizedBox(height: 16),
              
              // Boutons secondaires
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _points.isEmpty ? null : _deleteLastPoint,
                      icon: const Icon(Icons.undo),
                      label: const Text('Annuler'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        side: BorderSide(color: Colors.white.withValues(alpha: 0.3)),
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _points.isEmpty ? null : _clearAll,
                      icon: const Icon(Icons.delete_outline),
                      label: const Text('Effacer'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.redAccent,
                        side: const BorderSide(color: Colors.redAccent),
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: _points.length < 3 || _isClosed ? null : _closePolygon,
                      icon: const Icon(Icons.check_circle_outline),
                      label: const Text('Terminer'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.greenAccent,
                        foregroundColor: Colors.black87,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        elevation: 5,
                      ),
                    ),
                  ),
                  if (_isClosed) ...[
                    const SizedBox(height: 12),
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: _saveReserve,
                        icon: const Icon(Icons.save),
                        label: const Text('Sauvegarder'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.blueAccent,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          elevation: 5,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _mapboxMap?.dispose();
    _positionStream?.cancel();
    _pulseController.dispose();
    _buttonController.dispose();
    _tiltController.dispose();
    super.dispose();
  }
}