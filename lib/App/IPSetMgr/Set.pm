#!/usr/bin/perl
#################################################################
#################################################################

use strict;


#################################################################
#################################################################
##
## class for set
##
## We now use a set object to abstract the database handling
##
## We now use a db per set for the actual entries to avoid
## locking up the primary db. Users of a given set will typically
## be structured to behave sanely given the access/lock patterns
##
##
##
##
##
##
##
##
#################################################################
#################################################################

package App::IPSetMgr::Set;

$App::IPSetMgr::Set::VERSION = '1.0';

use Class::Accessorize::All;
use base qw(Class::Accessorize::All);

use DBI;

use File::Basename;

use Data::Dumper;
$Data::Dumper::Indent = 1;
$Data::Dumper::Sortkeys = 1;

#################################################################
#################################################################
##
## We require that the new be passed the primary db queue record
## which will contain the reference info to open the entries
## db for this set

sub
new
{
    my $protoverse = shift;
    my $class      = ref($protoverse) || $protoverse;

    my $self = $class->SUPER::new( shift || {}, @_,
            {
            # For access to parent properties/methods (like dbh)
            # MUST be present on init
            'main'      => undef,
            'verbose'   => 0,
            'debug'     => 0,

            'setname'   => undef,
            'database'  => undef,

            'dbh'       => undef,

            '_count_v4' => undef,
            '_count_v6' => undef,

            }
            );

    return undef
        if ! $self->main;

    return undef
        if $self->setname !~ m/^[\w_]+$/;

    return $self;
}

#################################################################
#################################################################
##
## Some elements are always retrieved from the parent

sub die         { my $self = shift; return $self->main->die(@_); }

sub print       { my $self = shift; return $self->main->print(@_); }
sub newtimer    { my $self = shift; return $self->main->newtimer(@_); }
sub endtimer    { my $self = shift; return $self->main->endtimer(@_); }

#################################################################
#################################################################

sub
Dump
{
    my $self = shift;
    my $d = Data::Dumper->new([$self], ['Set']);
    $d->Indent( 2 );
    $d->Sortkeys( sub { my $h = shift; return [ sort grep { !/^main$/} keys %$h ]; } );
    return $d->Dump;
}

#################################################################
#################################################################

sub
preflight_check
{
    my $self = shift;

    my ($dbh,$identity);

    # just in case it was already set
    $dbh = $self->dbh;

    if ( ! $dbh )
    {
        # by definition, we have a directory already to create these in.
        # Also the parent has ensured a clean database name

        $dbh = DBI->connect( 'dbi:SQLite:dbname='.  $self->database,
                                '', '',
                                { RaiseError => 0, PrintError => 0, AutoCommit => 1 },
                                );
        if ($dbh)
        {
            # OK, now we know about it
            $self->set( 'dbh', $dbh );

            # For sanity we store a single identity record in this db.
            $dbh->do( 'create table if not exists identity( setname text unique not null);' );
            $self->db_warn;

            # Check we have an identity record, and that it matches

            my $identity = $self->dbh->selectrow_hashref( "select * from identity limit 1", undef );
            if ($identity)
            {
                $self->die( join( ' ', 'Set',
                            $self->setname,
                            'database file has incorrect identity -',
                            $identity->{'setname'},
                            "\n",
                        ) )
                    if $self->setname ne $identity->{'setname'};
            }
            else
            {
                # New db, store the identity
                $dbh->do( 'insert into identity( setname ) values( ? )', undef, $self->setname );
                $self->db_warn( 'Unable to insert identity record for set - '. $self->setname, 1 );
            }

            $dbh->do( 'create table if not exists ip_entries(
                ip_addr text not null,
                ip_orig text,
                ip_family text,
                ip_src text,
                ip_comment text,
                last_hit integer
                );' );

            $self->db_warn;
            $dbh->do( 'create unique index if not exists ip_addr_idx on ip_entries( ip_addr );' );
            $self->db_warn;
            $dbh->do( 'create unique index if not exists ip_orig_idx on ip_entries( ip_orig );' );
            $self->db_warn;
            $dbh->do( 'create index if not exists src_idx on ip_entries( ip_src );' );
            $self->db_warn;

        }
        else
        {
            $self->print( 'Unable to open set database ', $self->database, ' - ', $DBI::errstr );
            $self->die;
        }
    }
    else
    {
        # Already got dbh ?
        $self->die( 'db already connected during preflight' );
    }
    return $dbh;
}


#################################################################
#################################################################
##
## mgmt


sub
db_warn
{
    my $self = shift;
    if ( $self->dbh->errstr )
    {
        print STDERR "DB: ", ($_[0] || ''), $self->dbh->errstr, "\n";
        $self->die if $_[1];
    }
}


#################################################################
#################################################################
##
## properties and maintenance subs

sub
_regen_counts
{
    my $self = shift;

    my $row = $self->dbh->selectall_hashref( "select ip_family,count(*) as count from ip_entries group by ip_family",
                  'ip_family', undef );
    $self->db_warn;

    $self->_count_v4( $row->{'4'}->{'count'} );
    $self->_count_v6( $row->{'6'}->{'count'} );

    return;
}

sub
flush_counts
{
    my $self = shift;
    $self->_count_v4( undef );
    $self->_count_v6( undef );
}

sub
count_v4
{
    my $self = shift;
    $self->_regen_counts
        if ! defined $self->_count_v4;
    return $self->_count_v4;
}

sub
count_v6
{
    my $self = shift;
    $self->_regen_counts
        if ! defined $self->_count_v6;
    return $self->_count_v6;
}


#################################################################
#################################################################
##
## mgmt

sub
__pure_ip_family
{
    my $ip = shift;

    my $l = ref($ip) ? $ip : App::IPSetMgr::Util::IP->new( $ip );

    print STDERR "IP: $ip - $l\n"
        if ! $l;

    return ( $l->ip, $l->broadcast, $l->family );
}

sub
find_ip
{
    my $self = shift;
    my $pure = shift;

    my $rv = $self->dbh->selectrow_hashref( "select from ip_entries where ip_addr = ?", undef, $pure );
    $self->db_warn( "Unable to find_ip( ". $self->setname. ", $pure ) ", 1 );

    return $rv;
}

sub
find_ip_by_addr
{
    my $self = shift;
    my $ip = shift;

    my ($t, $pure, $family) = __pure_ip_family( $ip );

    return $self->find_ip( $pure );
}

sub
flush_set
{
    my $self = shift;

    $self->dbh->do( "delete from ip_entries" );
    $self->db_warn( "Unable to flush_set( ". $self->setname. " ) ", 1 );

    return 1;
}

sub
flush_set_source
{
    my $self = shift;
    my $src = shift;

    $self->dbh->do( "delete from ip_entries where source = ?", undef, $src );
    $self->db_warn( "Unable to flush_set_source( ". $self->setname. ", $src ) ", 1 );

    return 1;
}


sub
delete_entry_by_orig_ip
{
    my $self = shift;
    my $ip = shift;

    $self->dbh->do( "delete from ip_entries where ip_orig = ?", undef, $ip );
    $self->db_warn( "Unable to delete ip_entries( ". $self->setname. ", $ip ) ", 1 );

    return;
}

sub
DeleteIPEntriesForQueue
{
    my $self = shift;

    my ($ip,$pure,$family);

    foreach my $ip( @_ )
    {
        print STDERR "Failed inputs ", Dumper(\@_)
            if ! $ip;
        ($ip, $pure, $family) = __pure_ip_family( $ip );
        $self->delete_entry_by_orig_ip( $pure );
    }

    return 1;
}

sub
AddIPEntriesForQueue
{
    my $self = shift;
    my $comment = shift || '';
    my $src = shift || '';

    my ($ip,$pure,$family);

    foreach my $ip( @_ )
    {
        ($ip, $pure, $family) = __pure_ip_family( $ip );

        $self->dbh->do( "insert into ip_entries( ip_addr, ip_orig, ip_family, ip_src, ip_comment)
                        values(?,?,?,?,?) on conflict (ip_addr) do nothing", undef,
                    $pure, $ip, $family, $src, $comment );

        $self->db_warn( "Unable to insert ip_entries( ". $self->setname. ", $pure ) ", 1 );
    }

    return 1;
}

sub
_add_ip
{
    my $self = shift;
    my $queue = shift;
    my $ip = shift;
    my $comment = shift || '';
    my $src = shift || '';
    my $bulk = shift || 0;

    my ($pure, $family);

    ($ip, $pure, $family) = __pure_ip_family( $ip );

    $self->dbh->do( "insert into ip_entries( queue, ip_addr, ip_orig, ip_family, ip_src, ip_comment)
                    values(?,?,?,?,?,?) on conflict (queue,ip_addr) do nothing", undef,
                $queue, $pure, $ip, $family, $src, $comment );

    $self->db_warn( "Unable to insert ip_entries( $queue, $pure ) " );

    return $bulk ? 1 : $self->_fetch_pure_ip_queue( $pure, $queue );
}

sub
counts_by_family
{
    my $self = shift;

    my ($row,$rv);

    $row = $self->dbh->selectall_hashref( "select ip_family,count(*) as count from ip_entries group by ip_family",
                  'ip_family', undef );
    $self->db_warn;
    $rv = {
            '4'     => $row->{'4'}->{'count'},
            '6'     => $row->{'6'}->{'count'},
        };

    return $rv;
}


sub
_fetch_queue_ip_entries
{
    my $self = shift;
    my $queue = shift;
    my $family = shift;
    my $offset = shift;

    my $t0 = $self->newtimer;
    #my $rows = $self->dbh->selectall_arrayref(
    #    "SELECT ip_orig from ip_entries where queue = ? and ip_family = ? order by ip_addr limit 1000 offset ?",
    #    { Slice => {} }, $queue, $family, $offset );
    my ($rows);

    if ($offset)
    {
        return undef;
    }

    $rows = $self->dbh->selectall_arrayref(
        "SELECT ip_orig from ip_entries where queue = ? and ip_family = ?",
        { Slice => {} }, $queue, $family );
    my $elapsed = $t0->elapsed;
    print STDERR "_fetch_queue_ip_entries: offset: $offset  rows: ", scalar(@$rows), " in $elapsed\n";
    $self->db_warn;
    return scalar(@$rows) ? $rows : undef;
}

sub
_apply_queue_family
{
    my $self = shift;
    my $queue = shift;
    my $family = shift;
    my $applyto = shift;

    my ( $sth, $rv, $cnt, $offset, $row, $rows );

    # not got an efficient cursor-like limit/offset
    # syntax worked out yet.
    # will keep this code in preparation, but for
    # now we let the fetch routine grab everything
    # at once, and then nothing.
    $offset = 0;

    while( ( $rows = $self->_fetch_queue_ip_entries( $queue->{'queue'}, $family, $offset ) ) )
    {
        $offset += scalar( @$rows );
        my $t0 = $self->newtimer;
        while( ( $row = shift(@$rows) ) )
        {
            $applyto->apply( $row->{'ip_orig'} );
        };
        my $elapsed = $t0->elapsed;
        print STDERR "Applied in $elapsed\n";
    };
    print STDERR "Return\n";

    return;
}

sub
_apply_these_queues
{
    my $self = shift;

    my ($nm, $queue, $all, $cnt, $shared, $offset, $apply4, $apply6 );

    foreach $nm( @_ )
    {
        $queue = $self->fetch_queue( $nm, 1 );

        if ( ! $queue || ! $queue->{'queue'} )
        {
            print STDERR "Unknown queue - $nm\n";
            next;
        }

        print STDERR "QUEUE: ", Dumper( $queue );

        ## TODO: how to work with shared queues (nft) ??
        #
        $apply4 = App::IPSetMgr::Apply::IPSet->new(
                        'name' => $queue->{'queue_v4'},
                        'family' => '4',
                        'maxsize' => $queue->{'count_v4'} || 0,
                        'explicit_max' => $queue->{'maxelem_v4'} || 0,
                        );
        #print STDERR Dumper( $apply );
        print STDERR "start set 4 \n";
        $apply4->start_new_set;
        print STDERR "apply set 4 \n";
        $self->_apply_queue_family( $queue, '4', $apply4 );
        print STDERR "finish set 4 \n";
        $apply4->finish_new_set;
        undef $apply4;

        print STDERR "Now for V6\n";


        $apply6 = App::IPSetMgr::Apply::IPSet->new(
                        'name' => $queue->{'queue_v6'},
                        'family' => '6',
                        'maxsize' => $queue->{'count_v6'} || 0,
                        'explicit_max' => $queue->{'maxelem_v6'} || 0,
                        );
        #print STDERR Dumper( $apply6 );
        $apply6->start_new_set;
        $self->_apply_queue_family( $queue, '6', $apply6 );
        $apply6->finish_new_set;
        undef $apply6;

    }
}


#################################################################
#################################################################

1;

#################################################################
## vi: sw=4 et
#################################################################
