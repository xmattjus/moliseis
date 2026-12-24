import 'package:moliseis/data/core/base_sync_repository.dart';
import 'package:moliseis/data/core/fetch_paginated_sync_dtos.dart';
import 'package:moliseis/data/data-sources/city_entity.dart';
import 'package:moliseis/data/dtos/city_dto.dart';
import 'package:moliseis/data/mappers/mappers.dart';
import 'package:moliseis/data/services/objectbox.dart';
import 'package:moliseis/domain/repositories/city_repository.dart';
import 'package:moliseis/generated/objectbox.g.dart';
import 'package:moliseis/utils/logging/logging.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class CityRepositoryImpl extends BaseSyncRepository<CityDto, CityEntity>
    implements CityRepository {
  CityRepositoryImpl({
    required Logger logger,
    required SupabaseClient supabaseClient,
    required ObjectBox objectBoxI,
  }) : _supabaseClient = supabaseClient,
       _box = objectBoxI.store.box<CityEntity>(),
       super(logger);

  final SupabaseClient _supabaseClient;
  final Box<CityEntity> _box;

  @override
  String get tableName => 'cities';

  @override
  String get entityName => 'city';

  @override
  Future<List<CityDto>> fetchRemote({DateTime? modifiedAtOrAfter}) =>
      fetchPaginatedSyncDtos(
        _supabaseClient,
        tableName,
        CityDtoMapper.fromMap,
        modifiedAtOrAfter: modifiedAtOrAfter,
      );

  @override
  CityEntity? getLocalById(int id) => _box.get(id);

  @override
  void put(CityEntity entity) => _box.put(entity);

  @override
  void putMany(List<CityEntity> entities) => _box.putMany(entities);

  @override
  CityEntity createEntity(CityDto dto) => dto.toEntity();

  @override
  CityEntity mergeEntity(CityDto dto, CityEntity existing) =>
      dto.mergeInto(existing);
}
