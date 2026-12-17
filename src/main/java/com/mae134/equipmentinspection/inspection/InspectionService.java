package com.mae134.equipmentinspection.inspection;

import com.mae134.equipmentinspection.equipment.Equipment;
import com.mae134.equipmentinspection.equipment.EquipmentRepository;
import com.mae134.equipmentinspection.exception.ResourceNotFoundException;
import com.mae134.equipmentinspection.user.User;
import com.mae134.equipmentinspection.user.UserRepository;
import jakarta.persistence.EntityManager;
import jakarta.persistence.LockModeType;
import java.util.List;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

@Service
public class InspectionService {

  private final InspectionRepository inspectionRepository;
  private final EquipmentRepository equipmentRepository;
  private final UserRepository userRepository;
  private final EntityManager entityManager;

  public InspectionService(
      InspectionRepository inspectionRepository,
      EquipmentRepository equipmentRepository,
      UserRepository userRepository,
      EntityManager entityManager) {

    this.inspectionRepository = inspectionRepository;
    this.equipmentRepository = equipmentRepository;
    this.userRepository = userRepository;
    this.entityManager = entityManager;
  }

  private InspectionResponse toResponse(Inspection inspection) {
    return new InspectionResponse(
        inspection.getId(),
        inspection.getEquipment().getId(),
        inspection.getUser().getId(),
        inspection.getInspectionAt(),
        inspection.getComment(),
        inspection.getCreatedAt(),
        inspection.getUpdatedAt());
  }

  @Transactional
  public InspectionResponse save(InspectionRequest request) {

    Equipment equipment =
        equipmentRepository
            .findById(request.equipmentId())
            .orElseThrow(
                () ->
                    new ResourceNotFoundException("Equipment not found: " + request.equipmentId()));

    User user = lockActiveUser(request.userId());

    Inspection inspection = new Inspection();

    inspection.setEquipment(equipment);
    inspection.setUser(user);
    inspection.setInspectionAt(request.inspectionAt());
    inspection.setComment(request.comment());

    Inspection savedInspection = inspectionRepository.save(inspection);

    return toResponse(savedInspection);
  }

  public List<InspectionResponse> findAll() {
    return inspectionRepository.findAll().stream().map(this::toResponse).toList();
  }

  public InspectionResponse findById(Long id) {
    Inspection inspection =
        inspectionRepository
            .findById(id)
            .orElseThrow(() -> new ResourceNotFoundException("Inspection not found: " + id));

    return toResponse(inspection);
  }

  @Transactional
  public InspectionResponse update(Long id, InspectionRequest request) {

    Inspection inspection =
        inspectionRepository
            .findById(id)
            .orElseThrow(() -> new ResourceNotFoundException("Inspection not found: " + id));

    // 担当者が変わったかどうかを、点検行をロックした状態で判定する。
    entityManager.refresh(inspection, LockModeType.PESSIMISTIC_WRITE);

    Equipment equipment =
        equipmentRepository
            .findById(request.equipmentId())
            .orElseThrow(
                () ->
                    new ResourceNotFoundException("Equipment not found: " + request.equipmentId()));

    if (!inspection.getUser().getId().equals(request.userId())) {
      inspection.setUser(lockActiveUser(request.userId()));
    }
    inspection.setEquipment(equipment);
    inspection.setInspectionAt(request.inspectionAt());
    inspection.setComment(request.comment());

    Inspection updatedInspection = inspectionRepository.saveAndFlush(inspection);

    return toResponse(updatedInspection);
  }

  private User lockActiveUser(Long userId) {
    User user =
        userRepository
            .findByIdForUpdate(userId)
            .orElseThrow(() -> new ResourceNotFoundException("User not found: " + userId));
    // ロック取得前に永続化コンテキストへ読み込まれていた状態を更新する。
    entityManager.refresh(user);
    if (!Boolean.TRUE.equals(user.getActive())) {
      throw new IllegalArgumentException("User is inactive: " + userId);
    }
    return user;
  }

  public void delete(Long id) {
    Inspection inspection =
        inspectionRepository
            .findById(id)
            .orElseThrow(() -> new ResourceNotFoundException("Inspection not found: " + id));

    inspectionRepository.delete(inspection);
  }
}
