/** Exercises Case closure through record DML, including partial saves. */
@IsTest(testFor='Flow:Case_Check_Incomplete_Tasks')
private with sharing class CaseTaskClosureTest {
    private static final String TASK_ERROR = '結案前請先完成所有未完成的 Task。';
    private static final String EXCEPTION_PERMISSION = 'Close_Case_With_Open_Tasks';

    private static User createCloser(Boolean supervisor) {
        User closer = new User(
            Alias = 'closer', LastName = 'Closure Test', Email = 'closer@example.invalid',
            Username = 'closer.' + UserInfo.getOrganizationId() + '.' + Crypto.getRandomLong() + '@example.invalid',
            ProfileId = [SELECT Id FROM Profile WHERE Name = 'Standard User' WITH SYSTEM_MODE LIMIT 1].Id,
            TimeZoneSidKey = 'Asia/Taipei', LocaleSidKey = 'en_US',
            EmailEncodingKey = 'UTF-8', LanguageLocaleKey = 'en_US'
        );
        insert as system closer;
        Set<String> names = new Set<String>{'Case_Resolution_Edit'};
        if (supervisor) {
            names.add('Case_Task_Closure_Exception');
        }
        List<PermissionSetAssignment> grants = new List<PermissionSetAssignment>();
        List<PermissionSet> permissions = [
            SELECT Id FROM PermissionSet WHERE Name IN :names AND NamespacePrefix = null WITH SYSTEM_MODE
        ];
        Assert.areEqual(names.size(), permissions.size(), 'Missing Case permission set');
        for (PermissionSet permission : permissions) {
            grants.add(new PermissionSetAssignment(AssigneeId = closer.Id, PermissionSetId = permission.Id));
        }
        insert as system grants;
        return closer;
    }

    private static Case openCase() {
        return new Case(Subject = 'Closure check', Origin = 'Phone', Status = 'New');
    }

    private static Case closure(Id caseId) {
        return new Case(Id = caseId, Status = 'Closed', Resolution_Code__c = 'Answered');
    }

    private static Task activity(Id caseId, Boolean completed) {
        return new Task(WhatId = caseId, Subject = 'Follow up', Priority = 'Normal',
            Status = completed ? 'Completed' : 'Not Started');
    }

    private static void assertRejected(Database.SaveResult result, String message) {
        Assert.isFalse(result.isSuccess(), 'Expected rejection: ' + message);
        Assert.areEqual(1, result.getErrors().size(), 'Unexpected errors: ' + result.getErrors());
        Assert.isTrue(result.getErrors()[0].getMessage().contains(message), 'Wrong rejection: ' + result.getErrors());
    }

    @IsTest
    static void blocksAnotherOwnersOpenTask() {
        Id otherOwner = UserInfo.getUserId();
        System.runAs(createCloser(false)) {
            Assert.isFalse(FeatureManagement.checkPermission(EXCEPTION_PERMISSION), 'Unexpected bypass');
            Case ticket = openCase();
            insert as user ticket;
            Task pending = activity(ticket.Id, false);
            pending.OwnerId = otherOwner;
            insert as system pending;
            Assert.areNotEqual(UserInfo.getUserId(), pending.OwnerId, 'Task must belong to another user');

            Test.startTest();
            update as user new Case(Id = ticket.Id, Subject = 'Still working');
            Database.SaveResult result = Database.update(closure(ticket.Id), false, AccessLevel.USER_MODE);
            Test.stopTest();

            assertRejected(result, TASK_ERROR);
            Assert.isFalse([SELECT IsClosed FROM Case WHERE Id = :ticket.Id WITH USER_MODE].IsClosed,
                'Rejected closure must roll back');
        }
    }

    @IsTest
    static void ignoresCompletedTasksAndFutureEvent() {
        System.runAs(createCloser(false)) {
            Case ticket = openCase();
            insert as user ticket;
            insert as user new List<Task>{activity(ticket.Id, true), activity(ticket.Id, true)};
            Datetime tomorrow = System.now().addDays(1);
            insert as user new Event(WhatId = ticket.Id, Subject = 'Follow up',
                StartDateTime = tomorrow, EndDateTime = tomorrow.addMinutes(30));

            Test.startTest();
            update as user closure(ticket.Id);
            Test.stopTest();

            Assert.isTrue([SELECT IsClosed FROM Case WHERE Id = :ticket.Id WITH USER_MODE].IsClosed,
                'Only incomplete Tasks should block closure');
        }
    }

    @IsTest
    static void supervisorBypassesOnlyTaskCheck() {
        System.runAs(createCloser(true)) {
            Assert.isTrue(FeatureManagement.checkPermission(EXCEPTION_PERMISSION), 'Missing supervisor exception');
            Case ticket = openCase();
            insert as user ticket;
            Task pending = activity(ticket.Id, false);
            insert as user pending;

            Test.startTest();
            Database.SaveResult missingCode = Database.update(
                new Case(Id = ticket.Id, Status = 'Closed'), false, AccessLevel.USER_MODE);
            update as user closure(ticket.Id);
            Test.stopTest();

            assertRejected(missingCode, '結案前請選擇結案代碼。');
            Assert.isTrue([SELECT IsClosed FROM Case WHERE Id = :ticket.Id WITH USER_MODE].IsClosed,
                'Supervisor with a resolution code should close');
            Assert.isFalse([SELECT IsClosed FROM Task WHERE Id = :pending.Id WITH USER_MODE].IsClosed,
                'The exception must not complete the Task');
        }
    }

    @IsTest
    static void isolatesFailuresIn200Cases() {
        System.runAs(createCloser(false)) {
            Assert.areEqual(100, verifyPartialSave(200), 'Wrong number of rejected Cases');
        }
    }

    @IsTest
    static void isolatesFailuresAcrossBatches() {
        System.runAs(createCloser(false)) {
            Assert.areEqual(126, verifyPartialSave(251), 'Wrong number of rejected Cases');
        }
    }

    private static Integer verifyPartialSave(Integer size) {
        List<Case> tickets = new List<Case>();
        for (Integer i = 0; i < size; i++) {
            tickets.add(openCase());
        }
        insert as user tickets;
        List<Task> tasks = new List<Task>();
        List<Case> changes = new List<Case>();
        Set<Id> blocked = new Set<Id>();
        for (Integer i = 0; i < size; i++) {
            Id caseId = tickets[i].Id;
            changes.add(closure(caseId));
            if (Math.mod(i, 2) == 0) {
                tasks.add(activity(caseId, false));
                blocked.add(caseId);
            } else if (Math.mod(i, 4) == 1) {
                tasks.add(activity(caseId, true));
            }
        }
        insert as user tasks;

        Test.startTest();
        List<Database.SaveResult> results = Database.update(changes, false, AccessLevel.USER_MODE);
        Test.stopTest();

        return assertOutcomes(tickets, blocked, results);
    }

    private static Integer assertOutcomes(List<Case> tickets, Set<Id> blocked, List<Database.SaveResult> results) {
        Assert.areEqual(tickets.size(), results.size(), 'Expected a result for each Case');
        Map<Id, Case> saved = new Map<Id, Case>([
            SELECT Id, IsClosed FROM Case WHERE Id IN :tickets WITH USER_MODE
        ]);
        Assert.areEqual(tickets.size(), saved.size(), 'All Cases must remain visible');
        Integer rejected = 0;
        for (Integer i = 0; i < tickets.size(); i++) {
            Id caseId = tickets[i].Id;
            if (blocked.contains(caseId)) {
                assertRejected(results[i], TASK_ERROR);
                rejected++;
            } else {
                Assert.isTrue(results[i].isSuccess(), 'Unexpected failure at ' + i + ': ' + results[i].getErrors());
                Assert.areEqual(caseId, results[i].getId(), 'Wrong successful Case at ' + i);
            }
            Assert.areEqual(!blocked.contains(caseId), saved.get(caseId)?.IsClosed, 'Wrong persisted state at ' + i);
        }
        return rejected;
    }
}
